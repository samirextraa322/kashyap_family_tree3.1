import express = require('express');
import request = require('supertest');
import { NestFactory } from '@nestjs/core';
import { loadAppConfig } from '../src/platform/config/app-config';
jest.mock('../src/app.module', () => ({AppModule: class {}}));
jest.mock('../src/platform/config/app-config', () => ({...jest.requireActual('../src/platform/config/app-config'),loadAppConfig:jest.fn()}));
jest.mock('@nestjs/core', () => ({...jest.requireActual('@nestjs/core'),NestFactory:{create:jest.fn()}}));

describe('SETTINGS 3/14 HTTP bootstrap', () => {
 const env={...process.env};
 afterEach(()=>{process.env={...env};jest.clearAllMocks();});
 async function start() {
  process.env.NODE_ENV='staging';
  (loadAppConfig as jest.Mock).mockReturnValue({deployed:true,nodeEnv:'staging',corsOrigins:['https://admin.example.invalid'],trustProxy:1,port:3000,role:'all'});
  const http=express();let origin: (value:string,cb:(error:Error|null,allowed:boolean)=>void)=>void=()=>undefined;
  const app={use:(...args: Parameters<typeof http.use>)=>http.use(...args),getHttpAdapter:()=>({getInstance:()=>http}),getHttpServer:()=>({}),enableShutdownHooks:jest.fn(),
   useBodyParser: (type:string,options:Parameters<typeof express.json>[0]) => http.use(type==='json'?express.json(options):express.urlencoded({...options,extended:true})),
   enableCors:(options:{origin:typeof origin})=>{origin=options.origin;},useGlobalPipes:jest.fn(),listen:jest.fn()};
  (NestFactory.create as jest.Mock).mockResolvedValue(app);
  jest.isolateModules(()=>require('../src/main'));
  await new Promise(resolve=>setImmediate(resolve));
  http.use((_req,res)=>{res.json({ok:true});});
  http.use((error:{status?:number;statusCode?:number},_req:express.Request,res:express.Response,_next:express.NextFunction)=>{res.status(error.status??error.statusCode??500).json({error:'rejected'});});
  return {http,origin};
 }
 it('3: unauthenticated ordinary routes reject large JSON with 413',async()=>{
  const {http}=await start();
  for(const path of ['/health/ready','/auth/login','/auth/email/request','/chat/conversations/c/messages','/families/f/picture/extra']) {
   await request(http).post(path).send({data:'x'.repeat(300_000)}).expect(413);
  }
 });
 it('3: preserves inline media wire paths for released builds 50–57, including aliases and query strings',async()=>{
  const {http}=await start();const data={dataBase64:'x'.repeat(300_000)};
  for(const path of ['/me/photo','/profile/photo','/me/claim-evidence','/profile/claim-evidence','/chat/conversations/c/attachments','/community/posts/p/media','/calendar/events/e/photos','/cultural/content/pictures','/families/f/picture']) {
   await request(http).post(path+'/?legacy=57').send(data).expect(200);
  }
  await request(http).post('/me/photo').send({dataBase64:'x'.repeat(16*1024*1024)}).expect(413);
 });
 it('14/2: staging only accepts the configured browser origins',async()=>{
  const {origin}=await start();const cb=jest.fn();
  origin('http://localhost:9999',cb);expect(cb).toHaveBeenCalledWith(expect.any(Error),false);
  cb.mockClear();origin('https://admin.example.invalid',cb);expect(cb).toHaveBeenCalledWith(null,true);
 });
});
