import type { INestApplication } from '@nestjs/common';
import {SeveralBackfillService} from '../../src/database/several-backfill.service';
import {completeSeveralBackfills} from '../helpers/family-fixture';
import {Test} from '@nestjs/testing';
import {ValidationPipe} from '@nestjs/common';
import {JwtService} from '@nestjs/jwt';
import {randomUUID} from 'crypto';
import {AppModule} from '../../src/app.module';
import {DatabaseService} from '../../src/database/database.service';
import {SessionRepository} from '../../src/database/repositories/session.repository';
import {getJwtSecret,JWT_ALGORITHM,JWT_AUDIENCE,JWT_ISSUER} from '../../src/modules/auth/auth.constants';
import {APP_CONFIG,AppConfig} from '../../src/platform/config/app-config';
import {applyHttpSecurity} from '../../src/platform/security/http-security';
import {assertDatabaseIsolation,createDisposableDatabase} from '../helpers/disposable-db';

/** The real module graph and production validation/security middleware, on a disposable database. */
export async function privacyApp(name:string, configure?: (app: INestApplication) => void) {
 process.env.NODE_ENV='test';
 const isolation=await createDisposableDatabase(name);
 await assertDatabaseIsolation(isolation.client,isolation.dbName);
 process.env.DB_NAME=isolation.dbName;
 const moduleRef=await Test.createTestingModule({imports:[AppModule]}).compile();
 const app=moduleRef.createNestApplication();
 applyHttpSecurity(app,moduleRef.get<AppConfig>(APP_CONFIG));
 app.useGlobalPipes(new ValidationPipe({whitelist:true,transform:true,forbidNonWhitelisted:true}));
 configure?.(app);
 await app.init();
 const db=moduleRef.get(DatabaseService);
 await assertDatabaseIsolation(db,isolation.dbName);
 await completeSeveralBackfills(db,moduleRef.get<AppConfig>(APP_CONFIG),moduleRef.get(SeveralBackfillService));
 const branchId=(await db.query<{id:string}>("INSERT INTO branches(code,name_nepali,name_english) VALUES('AONLY-fixture','AONLY-branch','AONLY-branch') RETURNING id")).rows[0].id;
 let phone=0;
 const account=async()=> (await db.query<{id:string}>('INSERT INTO user_accounts(phone_number,is_phone_verified,unlinked_profile) VALUES($1,true,\'{}\') RETURNING id',[`+97798000${String(++phone).padStart(5,'0')}`])).rows[0].id;
 const token=async(userId:string)=>{
  const session=await moduleRef.get(SessionRepository).createSession({userId,refreshTokenHash:randomUUID(),devicePlatform:'WEB',ipAddress:'127.0.0.1',userAgent:'privacy-fixture',expiresAt:new Date(Date.now()+2*3600000)});
  return moduleRef.get(JwtService).sign({sub:userId,sid:session.id,tokenType:'access'},{secret:getJwtSecret(),issuer:JWT_ISSUER,audience:JWT_AUDIENCE,algorithm:JWT_ALGORITHM,expiresIn:'2h'});
 };
 return {app,moduleRef,db,branchId,account,token,close:async()=>{await app.close();await isolation.cleanup();}};
}
