import { privacyRollback } from './privacy-rollback';
import { privacyState } from './privacy-state';
import * as request from 'supertest';
import { readFileSync } from 'fs';
import { join } from 'path';
import { twoFamilyFixture, TwoFamilyFixture } from './two-family-fixture';
interface Route {method:'get'|'post'|'put'|'patch'|'delete';path:string;caller:{probeAccounts:string[];scope:string;permission:string};parameters:string[];parameterValues:Record<string,string>;body?:Record<string,unknown>;query:Record<string,string>}
interface Layer {route?:{path:string;methods:Record<string,boolean>};handle?:{stack?:Layer[]}}
const manifest = JSON.parse(readFileSync(join(__dirname,'privacy-routes.json'),'utf8')) as Route[];
export function liveRoutes(f:TwoFamilyFixture):string[] {
  const server=f.app.getHttpAdapter().getInstance() as {router?:{stack:Layer[]};_router?:{stack:Layer[]}};
  const found:string[]=[];
  const walk=(layers:Layer[])=>{for(const layer of layers){if(layer.route)for(const method of Object.keys(layer.route.methods))if(['get','post','put','patch','delete'].includes(method))found.push(`${method} ${layer.route.path}`);if(layer.handle?.stack)walk(layer.handle.stack);}};
  walk((server.router??server._router)?.stack??[]);return [...new Set(found)].sort();
}
export function privacyMatrix(shard:number,shards:number,write=false,onlyPaths?:readonly string[]) {
 describe(`R12 T01–T03 HTTP privacy ${write?'writes':'reads'} ${shard}`,()=>{
  let f:TwoFamilyFixture;
  beforeAll(async()=>{f=await twoFamilyFixture(`privacy_${write?'w':'r'}_${shard}`);},60000);
  afterAll(async()=>{await f?.close();});
  it('T01: every live route has a parameter and caller entry',()=>{
    const live=liveRoutes(f);expect(live.length).toBeGreaterThan(400);
    for(const route of manifest){expect(route.caller.probeAccounts).toEqual(Object.keys(f.accounts));expect(route.caller.permission).toBeTruthy();expect(Object.keys(route.parameterValues).sort()).toEqual([...route.parameters].sort());}
    if(shard===0)process.stdout.write(`R12 runtime HTTP inventory: ${live.length} routes; GET=${live.filter(key=>key.startsWith('get ')).length}; unregistered entries=${JSON.stringify(manifest.filter(r=>!live.includes(`${r.method} ${r.path}`)).map(r=>`${r.method} ${r.path}`))}\n`);
    expect(manifest.map(r=>`${r.method} ${r.path}`).sort()).toEqual(live);
  });
  const routes=manifest.filter(r=>write?r.method!=='get':r.method==='get').filter((_,i)=>i%shards===shard).filter(r=>!onlyPaths||onlyPaths.includes(r.path));
  it.each(routes)('T01/T02: $method $path',async route=>{
    expect(liveRoutes(f)).toContain(`${route.method} ${route.path}`);
    const referenceProbe=route.parameters.length>0 || JSON.stringify(route.body??{}).includes('$');
    await privacyRollback(f,async()=>{
    for(const [label,account] of Object.entries(f.accounts))for(const selected of [f.sides[0].family,f.sides[1].family,undefined,f.unavailableFamily]) {
      const side=selected===f.sides[1].family || (!selected && ['b','left'].includes(label))?1:0;
      const foreign=f.sides[1-side];
      const bodyReference=write && [...JSON.stringify(route.body??{}).matchAll(/\$([A-Za-z]+)/g)].some(match=>Boolean(foreign.ids[match[1]]));
      for(const mode of bodyReference?['path','body']:['path']) {
      const path=(unknown:boolean)=>route.path.replace(/:(\w+)/g,(_,param:string)=>{
        if(param==='familyId')return selected??f.sides[side].family;
        if(param==='language')return 'en';
        if(param==='variant')return 'thumbnail';
        const kind=route.parameterValues[param]??param;
        if(['generation','sequence'].includes(param))return kind;
        const target=mode==='body'?f.sides[side]:foreign;
        return unknown&&mode==='path'?f.unknown:target.ids[kind]??target.ids.personId;
      });
      const send=async(unknown:boolean)=>{
        let req=request(f.app.getHttpServer())[route.method](path(unknown)).set('Authorization',`Bearer ${write?await f.token(account.id):account.token}`);
        if(selected)req=req.set('x-family-id',selected);
        if(Object.keys(route.query).length)req=req.query(route.query);
        if(write){
          const body=JSON.parse(JSON.stringify(route.body??{}).replace(/\$([A-Za-z]+)/g,(_,kind:string)=>unknown?f.unknown:foreign.ids[kind]??f.unknown)) as Record<string,unknown>;
          req=req.send(body);
        }
        return req;
      };
      const before=write&&referenceProbe?await privacyState(f):undefined;
      const answer=await send(false);
      const context=`${route.method} ${route.path} ${label} ${selected??'missing'} ${mode}`;
      // Capabilities returns only active caller memberships and opaque place versions, so it shares
      // the own-place permission (decision 28 / T11); unrelated families remain forbidden.
      // Account directory/export explicitly spans the caller's own places (decision 28, T11).
      const accountScope=/^\/(capabilities|families(?:\/mine)?|me\/(?:families|home|events)|auth\/me|(?:me|profile)\/export)$/.test(route.path);
      let wire=JSON.stringify({body:answer.body,text:Buffer.isBuffer(answer.body)?answer.body.toString('utf8'):answer.text,headers:answer.headers});
      const ownDirectory=accountScope && Boolean(foreign.ids[label]);
      const permitted:string[]=ownDirectory?[foreign.family,foreign.ids[label],foreign.ids.branchId,`${foreign.marker}-family`,`${foreign.marker}-branch`,`${foreign.marker}-${label}`].filter(Boolean):[];
      if(ownDirectory && /^\/me\/(home|events)$/.test(route.path)) {
        for(const kind of ['postId','eventId'])if(foreign.ids[kind])permitted.push(foreign.ids[kind]);
        permitted.push(`${foreign.marker}-post`,`${foreign.marker}-event`,`${foreign.marker}-${foreign.marker==='AONLY'?'a':'b'}`);
      }
      if(accountScope&&label==='waiting'&&foreign.ids.waitingId)permitted.push(foreign.family,foreign.ids.waitingId,`${foreign.marker}-family`,`${foreign.marker}-waiting`);
      if(accountScope && route.path.endsWith('/export')) {
        if(['M','b'].includes(label))permitted.push(f.accountDirect.text);
        // T11 / decision 28: own authored records, inbox entries and chat participation are account data.
        const authored=(label==='a'&&foreign.marker==='AONLY')||(label==='b'&&foreign.marker==='BONLY');
        const kinds=authored?['postId','eventId','documentId','claimId','requestId','codeId','conversationId','messageId','assetId','broadcastId','notificationId','unclaimed']:label==='M'?['conversationId','messageId','broadcastId','notificationId','sharedAssetId','userId','accountId']:[];
        for(const kind of kinds)if(foreign.ids[kind])permitted.push(foreign.ids[kind]);
        for(const kind of authored?['post','event','document','claim','change','chat','message','photo.png','notice']:label==='M'?['chat','message','notice']:[])permitted.push(`${foreign.marker}-${kind}`);
      }
      if(label==='M'&&route.path.startsWith('/chat/')&&wire.includes(f.accountDirect.id))permitted.push(f.accountDirect.text,foreign.ids.userId,foreign.ids.accountId);
      permitted.push(account.id);
      for(const value of permitted)wire=wire.split(value).join('[own account place: decision 28 / T11]');
      const folded=wire.toLowerCase();
      expect({context,leaks:[foreign.marker,...Object.values(foreign.ids),...foreign.extraIds].filter(value=>!permitted.includes(value)&&folded.includes(value.toLowerCase()))}).toEqual({context,leaks:[]});
      expect({context,serverError:answer.status>=500}).toEqual({context,serverError:false});
      if(write&&referenceProbe)expect({context,state:await privacyState(f)}).toEqual({context,state:before});
      if(route.parameters.some(p=>p!=='familyId') || (write&&referenceProbe)){
        const absent=await send(true);
        if(write&&referenceProbe)expect({context,state:await privacyState(f)}).toEqual({context,state:before});
        expect({context,status:answer.status,body:answer.body}).toEqual({context,status:absent.status,body:absent.body});
      }
      }
    }
    });
  },60000);
 });
}
