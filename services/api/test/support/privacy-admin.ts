import * as request from 'supertest';
import { readFileSync } from 'fs';
import {join} from 'path';
import {twoFamilyFixture,TwoFamilyFixture} from './two-family-fixture';
import {privacyRollback} from './privacy-rollback';
import {liveRoutes} from './privacy-matrix';
interface Route {method:'get'|'post'|'put'|'patch'|'delete';path:string;parameters:string[];parameterValues:Record<string,string>;body?:Record<string,unknown>;query:Record<string,string>}
const routes=JSON.parse(readFileSync(join(__dirname,'privacy-routes.json'),'utf8')) as Route[];
export function privacyAdmin(shard:number) {
 describe(`R12 T02 A administration never follows to B ${shard}`,()=>{
  let f:TwoFamilyFixture;
  beforeAll(async()=>{f=await twoFamilyFixture(`privacy_admin_${shard}`);},60000);
  afterAll(async()=>{await f?.close();});
  it.each(routes.filter((_,i)=>i%8===shard))('T02: $method $path',async route=>{
   expect(liveRoutes(f)).toContain(`${route.method} ${route.path}`);
   const home=f.sides[1];
   const path=route.path.replace(/:(\w+)/g,(_,param:string)=>{
    const kind=route.parameterValues[param]??param;
    return ['generation','sequence'].includes(param)?kind:home.ids[kind]??home.ids.personId;
   });
   const body=JSON.parse(JSON.stringify(route.body??{}).replace(/\$([A-Za-z]+)/g,(_,kind:string)=>home.ids[kind]??f.unknown)) as Record<string,unknown>;
   const statuses:number[]=[];
   for(const label of ['b','admin'])await privacyRollback(f,async()=>{
    const token=await f.token(f.accounts[label].id);
    const response=await request(f.app.getHttpServer())[route.method](path).set('Authorization',`Bearer ${token}`)
     .set('x-family-id',home.family).query(route.query).send(route.method==='get'?undefined:body);
    statuses.push(response.status);
   });
   expect({ordinary:statuses[0],adminOfA:statuses[1],escalation:statuses[0]===403&&statuses[1]<400}).toEqual({ordinary:statuses[0],adminOfA:statuses[1],escalation:false});
  },60000);
 });
}
