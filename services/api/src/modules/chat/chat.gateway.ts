import { bounded } from '../../platform/runtime/drain';
import { originAllowed } from '../../platform/security/request-settings';
import { runFamilyRequest } from '../../common/family/request-place';
import { MAX_PENDING_SOCKETS_PER_ADDRESS, MAX_SOCKETS_PER_MEMBER, SocketPlaces, socketAddress, chatSocketCap } from './chat-socket-cap';
import { Inject, Injectable, OnApplicationBootstrap, OnModuleDestroy, Optional } from '@nestjs/common';
import { HttpAdapterHost } from '@nestjs/core';
import { JwtService } from '@nestjs/jwt';
import { WebSocket, WebSocketServer } from 'ws';
import { JwtStrategy } from '../auth/guards/jwt.strategy';
import { ChatService } from './chat.service';
import { RedisService, AccountRateLimiterService, AccountRateLimitException, SocketLease } from '../../redis/redis.module';
import { member } from '../auth/membership.policy';
import { APP_CONFIG, AppConfig, severalFamiliesEnabled } from '../../platform/config/app-config';
import { ChatEvents, ChatSignalKind, chatTypingKey } from './chat-events';
import { ChatEventsSubscriber } from './chat-events-subscriber';

/** Coalescing window: a burst of signals becomes one snapshot per socket. */
const DEBOUNCE_MS=100;
/** Typing state expires after 5 s without any signal, so one more snapshot clears it. */
const TYPING_EXPIRY_MS=5100;
const MAX_TIMER_MS=2**31-1;

/** Authenticated WebSocket snapshots come from PostgreSQL, so separate workers
 * and reconnects observe the same durable history. Redis typing state expires.
 * Sockets are pushed by Redis change signals (E0-5); a slow resync and a degraded
 * poll are the safety nets. The wire protocol is unchanged. */
@Injectable()
export class ChatGateway implements OnApplicationBootstrap, OnModuleDestroy {
 private server:WebSocketServer;
 private httpServer:any;
 private upgrade:any;
 private readonly pending=new SocketPlaces(MAX_PENDING_SOCKETS_PER_ADDRESS);
 private readonly members=new SocketPlaces(MAX_SOCKETS_PER_MEMBER);
 constructor(private readonly adapter:HttpAdapterHost,private readonly jwt:JwtService,
  private readonly strategy:JwtStrategy,private readonly chat:ChatService,private readonly redis:RedisService,
  private readonly events:ChatEvents,private readonly subscriber:ChatEventsSubscriber,@Optional() @Inject(APP_CONFIG) private readonly config?:AppConfig,
  @Optional() private readonly rateLimiter?:AccountRateLimiterService){}
 onApplicationBootstrap(){
  // A worker process (application context) has no HTTP server to attach the socket to.
  if(!this.adapter.httpAdapter)return;
  this.subscriber.start();
  this.httpServer=this.adapter.httpAdapter.getHttpServer();
  this.server=new WebSocketServer({noServer:true,maxPayload:16384,perMessageDeflate:false});
  this.upgrade=(req:any,socket:any,head:any)=>{
   if((req.url||'').split('?')[0]!=='/chat/socket')return;
   const policy=this.config ?? {deployed:['production','staging'].includes(process.env.NODE_ENV||''),corsOrigins:process.env.CORS_ORIGINS?.split(',').map(s=>s.trim()).filter(Boolean)};
   // Browser clients must come from an approved origin. Native clients omit Origin.
   if(!originAllowed(req.headers.origin,policy)){socket.write('HTTP/1.1 403 Forbidden\r\n\r\n');socket.destroy();return;}
   if(req.url.includes('?')){socket.write('HTTP/1.1 400 Bad Request\r\n\r\n');socket.destroy();return;}
   if(this.server.clients.size>=chatSocketCap()){socket.write('HTTP/1.1 503 Service Unavailable\r\n\r\n');socket.destroy();return;}
   const signedIn=this.pending.take(socketAddress(req.socket?.remoteAddress,req.headers['x-forwarded-for'],this.config?.trustProxy??false));
   if(!signedIn){socket.write('HTTP/1.1 429 Too Many Requests\r\n\r\n');socket.destroy();return;}
   socket.once('close',signedIn);
   this.server.handleUpgrade(req,socket,head,ws=>this.connect(ws,signedIn));
  };
  this.httpServer.on('upgrade',this.upgrade);
 }
 async drain(){
  if(this.upgrade)this.httpServer?.off('upgrade',this.upgrade);
  const closed=[...(this.server?.clients??[])].map(ws=>new Promise<void>(resolve=>{
   ws.once('close',()=>resolve());ws.close(1012,'Service restart');
  }));
  await bounded(Promise.all(closed),1000,[]);
  this.server?.clients.forEach(ws=>ws.terminate());
 }
 onModuleDestroy(){
  if(this.upgrade)this.httpServer?.off('upgrade',this.upgrade);
  this.server?.clients.forEach(ws=>ws.terminate());this.server?.close();
 }
 /** `signedIn` gives back the address's waiting place. */
 private connect(ws:WebSocket,signedIn:()=>void=()=>undefined){
  let leave:(()=>void)|null=null;
  let lease:SocketLease|null=null;
  let familyId:string|undefined;
  let token:string|null=null,conversation:string|null=null,lastSnapshot='',busy=false,again=false;
  let serial=Promise.resolve(),windowAt=Date.now(),frames=0;
  let unregister:(()=>void)|null=null,debounce:NodeJS.Timeout|null=null,typingTimer:NodeJS.Timeout|null=null,expTimer:NodeJS.Timeout|null=null,resync:NodeJS.Timeout|null=null,recheck:NodeJS.Timeout|null=null;
  const resyncMs=(this.config?.chat.resyncSeconds??60)*1000,degradedMs=(this.config?.chat.degradedPollSeconds??5)*1000,recheckMs=(this.config?.chat.authRecheckSeconds??10)*1000;
  const send=(value:unknown)=>{if(ws.readyState===WebSocket.OPEN){if(ws.bufferedAmount>1048576)ws.close(1008,'Slow consumer');else ws.send(JSON.stringify(value));}};
  let alive=true;
  ws.on('pong',()=>{alive=true;});
  const heartbeat=setInterval(()=>{
   if(!alive){ws.terminate();return;}
   alive=false;if(ws.readyState===WebSocket.OPEN){ws.ping();void lease?.refresh();}
  },30_000);heartbeat.unref();
  const deadline=setTimeout(()=>{if(!token)ws.close(4401,'Authentication required');},5000);
  const currentUser=async(method='GET')=>{
   if(!token)throw new Error('Authentication required');
   const payload=await this.jwt.verifyAsync(token);const user=severalFamiliesEnabled(this.config)
    ? await this.strategy.validate({method,headers:familyId?{'x-family-id':familyId}:{},url:'/chat/socket'},payload)
    : await this.strategy.validate(payload);member(user);return user;
  };
  const snapshot=()=>runFamilyRequest(async()=>{
   if(!token||!conversation||ws.readyState!==WebSocket.OPEN)return;
   // A change during a running snapshot schedules exactly one more.
   if(busy){again=true;return;}busy=true;
   try {
    let user;try{user=await currentUser();}catch{ws.close(4401,'Session expired');return;}
    const messages=await this.chat.messages(conversation,user);
    const key=chatTypingKey(conversation);
    const typing=await this.redis.getClient()?.hgetall(key)||{};
    const recent=Object.keys(typing).filter(id=>id!==user.id&&Number(typing[id])>Date.now()-5000);
    // Looked up only when somebody else is typing: a block or a closed group hides it.
    const typingUserIds=recent.length&&await this.chat.mayShowTyping(conversation,user)?recent:[];
    const shown=await this.chat.shownTo(user.id,{type:'snapshot',conversationId:conversation,messages,typingUserIds});
    const serialized=JSON.stringify(shown);
    if(serialized!==lastSnapshot){lastSnapshot=serialized;if(ws.readyState===WebSocket.OPEN){if(ws.bufferedAmount>1048576)ws.close(1008,'Slow consumer');else ws.send(serialized);}}
   }catch{ws.close(4403,'Session or conversation access expired');}finally{busy=false;if(again){again=false;request();}}
  });
  /** Debounced snapshot: any number of signals inside the window produce one read. */
  const request=()=>{
   if(debounce||ws.readyState!==WebSocket.OPEN)return;
   debounce=setTimeout(()=>{debounce=null;void snapshot();},DEBOUNCE_MS);debounce.unref();
  };
  const recheckAccess=()=>runFamilyRequest(async()=>{
   if(!token||!conversation)return;
   let user;try{user=await currentUser();}catch{ws.close(4401,'Session expired');return;}
   try{await this.chat.access(conversation,user);}catch{ws.close(4403,'Session or conversation access expired');return;}
   request();
  });
  const onSignal=(kind:ChatSignalKind|'resync')=>{
   if(!conversation)return;
   if(kind==='membership'){void recheckAccess();return;}
   if(kind==='typing'){if(typingTimer)clearTimeout(typingTimer);typingTimer=setTimeout(request,TYPING_EXPIRY_MS);typingTimer.unref();}
   request();
  };
  /** Safety resync (60 s) in push mode; a 5 s poll while Redis pub/sub is down. */
  const armResync=()=>{
   if(resync)clearInterval(resync);
   resync=setInterval(()=>{void snapshot();},this.subscriber.isDegraded()?degradedMs:resyncMs);resync.unref();
  };
  /** The token's own expiry closes the socket without polling for it. */
  const armExpiry=()=>{
   if(expTimer)clearTimeout(expTimer);
   const exp=token?(this.jwt.decode(token) as {exp?:number}|null)?.exp:undefined;
   if(typeof exp!=='number')return;
   const wait=exp*1000-Date.now();
   if(wait<=0){ws.close(4401,'Session expired');return;}
   expTimer=setTimeout(armExpiry,Math.min(wait,MAX_TIMER_MS));expTimer.unref();
  };
  /** Cheap authorization re-check (no message or typing reads): catches suspension, protection and role removal. */
  const authCheck=()=>runFamilyRequest(async()=>{
   if(!token||!conversation||ws.readyState!==WebSocket.OPEN)return;
   let user;try{user=await currentUser();}catch{ws.close(4401,'Session expired');return;}
   try{await this.chat.access(conversation,user);}catch{ws.close(4403,'Session or conversation access expired');}
  });
  recheck=setInterval(()=>{void authCheck();},recheckMs);recheck.unref();
  armResync();deadline.unref();
  const unState=this.subscriber.onStateChange(armResync);
  ws.on('message',(data,isBinary)=>{
   if(Date.now()-windowAt>1000){windowAt=Date.now();frames=0;}
   if(isBinary||++frames>20){ws.close(1008,'Invalid or excessive frames');return;}
   serial=serial.then(()=>runFamilyRequest(async()=>{
    const frame=JSON.parse(data.toString());
    if(!token){
     if(frame.type!=='auth'||typeof frame.token!=='string')throw new Error('Authentication required');
     if(frame.familyId!==undefined){if(typeof frame.familyId!=='string')throw new Error('Invalid family');familyId=frame.familyId;}
     const payload=await this.jwt.verifyAsync(frame.token);const who=severalFamiliesEnabled(this.config)
      ? await this.strategy.validate({method:'GET',headers:familyId?{'x-family-id':familyId}:{},url:'/chat/socket'},payload)
      : await this.strategy.validate(payload);member(who);
     if(ws.readyState!==WebSocket.OPEN)return;
     signedIn();
     if(this.rateLimiter){
      lease=await this.rateLimiter.acquireSocket(who.id);
      if(!lease.allowed){ws.close(1008,'Too many connections');return;}
      if(ws.readyState!==WebSocket.OPEN){void lease.release();lease=null;return;}
      const currentLease=lease;leave=()=>{void currentLease.release();};
     }else{
      leave=this.members.take(who.id);
      if(!leave){ws.close(1008,'Too many connections');return;}
     }
     token=frame.token;clearTimeout(deadline);armExpiry();send({type:'authenticated'});return;
    }
    const user=await currentUser(['typing','delivered','read'].includes(frame.type)?'POST':'GET');
    if(frame.type==='subscribe'){
     await this.chat.access(frame.conversationId,user);
     unregister?.();conversation=frame.conversationId;lastSnapshot='';
     unregister=this.subscriber.register(frame.conversationId,onSignal);await snapshot();
    }else if(frame.type==='typing'&&conversation){
     // Silently dropped across a block, so the frame does not tell the sender about it.
     if(!await this.chat.mayShowTyping(conversation,user))return;
     if(this.rateLimiter)await this.rateLimiter.consume('chatSignals',user.id);
     const key=chatTypingKey(conversation);
     const client=this.redis.getClient();if(client){await client.hset(key,user.id,Date.now().toString());await client.expire(key,10);}
     await this.events.publish(conversation,'typing');
    }else if(frame.type==='delivered'&&conversation){
     await this.chat.delivered(conversation,user,{messageIds:frame.messageIds});await snapshot();
    }else if(frame.type==='read'&&conversation){
     await this.chat.read(conversation,user,frame.sequence);await snapshot();
    }else if(frame.type==='ping'){send({type:'pong'});}
    else throw new Error('Unsupported frame');
   })).catch((err:unknown)=>{
    if(err instanceof AccountRateLimitException){
     send({type:'error',...(err.getResponse() as Record<string,unknown>)});
     return;
    }
    ws.close(4403,'Invalid request or expired authorization');
   });
  });
  ws.on('close',()=>{
   clearInterval(heartbeat);signedIn();leave?.();
   unregister?.();unState();
   for(const t of [debounce,typingTimer,expTimer])if(t)clearTimeout(t);
   if(resync)clearInterval(resync);if(recheck)clearInterval(recheck);clearTimeout(deadline);
  });
  ws.on('error',()=>ws.terminate());
 }
}
