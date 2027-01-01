import { Module } from '@nestjs/common';
import { NestFactory } from '@nestjs/core';

const flush = async () => { for (let i=0;i<40;i++) await Promise.resolve(); };
describe('DRAIN-91 actual HTTP entrypoint signal wiring', () => {
  it('keeps the installed Nest dependency hooks alive until a running request finishes, including a second signal', async () => {
    jest.useFakeTimers();
    const closed=jest.fn();
    @Module({providers:[{provide:'dependency',useValue:{onModuleDestroy:closed}}]})
    class ProbeModule {}
    const context=await NestFactory.createApplicationContext(ProbeModule,{logger:false});
    let finish!:()=>void;const request=new Promise<void>(resolve=>{finish=resolve;});
    const http={close:jest.fn((done:()=>void)=>{void request.then(done);}),closeIdleConnections:jest.fn(),closeAllConnections:jest.fn()};
    const sockets=jest.fn(async()=>undefined);
    const app={getHttpServer:()=>http,get:()=>({drain:sockets}),use:jest.fn(),enableCors:jest.fn(),useGlobalPipes:jest.fn(),listen:jest.fn(async()=>undefined),
      close:()=>context.close(),enableShutdownHooks:context.enableShutdownHooks.bind(context)};
    Object.assign(context,{dispose:()=>new Promise<void>(resolve=>http.close(resolve))});
    const exit=jest.spyOn(process,'exit').mockImplementation((()=>undefined) as never);
    const kill=jest.spyOn(process,'kill').mockReturnValue(true);
    const beforeTerm=new Set(process.listeners('SIGTERM')),beforeInt=new Set(process.listeners('SIGINT'));
    const mocks=['@nestjs/core','../src/app.module','../src/modules/chat','../src/platform/security/http-security','../src/platform/security/request-settings','../src/platform/config/api-docs'];
    try {
      jest.doMock('@nestjs/core',()=>({...jest.requireActual('@nestjs/core'),NestFactory:{create:async()=>app}}));
      jest.doMock('../src/platform/config/api-docs',()=>({apiDocsEnabled:()=>false}));
      jest.doMock('../src/app.module',()=>({AppModule:class {}}));
      jest.doMock('../src/modules/chat',()=>({ChatGateway:class {}}));
      jest.doMock('../src/platform/security/http-security',()=>({applyHttpSecurity:jest.fn()}));
      jest.doMock('../src/platform/security/request-settings',()=>({applyRequestParsers:jest.fn(),originAllowed:()=>true}));
      jest.isolateModules(()=>{require('../src/main');});await flush();
      expect(app.listen).toHaveBeenCalled();
      process.emit('SIGTERM');await flush();process.emit('SIGINT');await flush();
      expect(closed).not.toHaveBeenCalled();
      expect(http.closeIdleConnections).toHaveBeenCalledTimes(1);
      expect(sockets).toHaveBeenCalledTimes(1);
      finish();await flush();
      expect(closed).toHaveBeenCalledTimes(1);expect(exit).toHaveBeenCalledWith(0);
    } finally {
      finish();await flush();
      for(const listener of process.listeners('SIGTERM'))if(!beforeTerm.has(listener))process.off('SIGTERM',listener);
      for(const listener of process.listeners('SIGINT'))if(!beforeInt.has(listener))process.off('SIGINT',listener);
      await context.close();jest.clearAllTimers();jest.useRealTimers();exit.mockRestore();kill.mockRestore();
      for(const mock of mocks)jest.dontMock(mock);
    }
  });
});
