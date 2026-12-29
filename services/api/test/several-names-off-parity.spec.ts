import { readFileSync } from 'fs';
import { join } from 'path';
import { runInNewContext } from 'vm';
import { transpileModule, ModuleKind, ScriptTarget } from 'typescript';
import { memberNames } from '../src/common/names/member-names';
import { accountPersonSql, runFamilyRequest } from '../src/common/family/request-place';
import { DatabaseService } from '../src/database/database.service';

describe('R13 names switch-off SQL and response parity',()=>{
  it('matches the pre-R13 implementation, including SQL parameters and visibility projection',async()=>{
    const source=readFileSync(join(__dirname,'fixtures/member-names-pre-r13.txt'),'utf8');
    const exports:Record<string,unknown>={};
    runInNewContext(transpileModule(source,{compilerOptions:{module:ModuleKind.CommonJS,target:ScriptTarget.ES2022}}).outputText,{
      exports,require:()=>({accountPersonSql}),
    });
    const old=exports.memberNames as typeof memberNames;
    for(const sees of [undefined,()=>false as const,()=> 'NAME' as const,()=> 'NEAR' as const]) {
      const rows=[{id:'fictional-author',person:{id:'fictional-person'},name:'Fictional Name',name_ne:null,name_en:'Fictional Name'}];
      const before=jest.fn().mockResolvedValue({rows}),after=jest.fn().mockResolvedValue({rows});
      const args=['fictional-author',null,'fictional-author'];
      const previous=await runFamilyRequest(()=>old({query:before} as unknown as DatabaseService,args,'fictional-viewer',undefined,sees));
      const current=await runFamilyRequest(()=>memberNames({query:after} as unknown as DatabaseService,args,'fictional-viewer',undefined,sees));
      expect([...current]).toEqual([...previous]);expect(after.mock.calls).toEqual(before.mock.calls);
    }
  });
});
