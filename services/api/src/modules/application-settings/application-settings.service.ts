import { requireCurrentSuperAdmin } from '../../common/authority/super-admin';
import type {PoolClient} from 'pg';
import {Injectable,BadRequestException,ConflictException} from '@nestjs/common';
import {ApplicationSettingDto,ApplicationSettingHistoryDto} from '@kashyap/contracts';
import {DatabaseService} from '../../database/database.service';
import {AuditOutboxRepository} from '../../database/repositories/audit-outbox.repository';
import { allowedFields, textField } from '../../common/validation/request-fields';
import {settingCatalog,settingDefinition,settingValue,integerSettingValue,numberSettingValue,booleanSettingValue,stringArraySettingValue,RELATIVES_GENERATIONS_KEY,FAMILY_LINE_GENERATIONS_KEY,BS_CONVERSION_APPROVED_KEY,MUTUAL_CONSENT_BRANCHES_KEY,AUTO_PROPOSE_THRESHOLD_KEY,SAMPLE_REVIEW_DEADLINE_DAYS_KEY,GA_SAMPLING_ENABLED_KEY} from './application-settings.catalog';

 const CALENDAR_POLICY_KEYS = ['calendar.max_invitees','calendar.max_audience_persons','calendar.max_audience_edges','calendar.preview_ttl_minutes'] as const;

export interface FamilyReach{relativesGenerations:number;lineGenerations:number|null}
export interface FamilyReachRow{setting_key:string;value:unknown}

/** What the two stored rows say. The one place that reads them, however they were fetched. */
export function familyReachOf(rows:readonly FamilyReachRow[]):FamilyReach{
 const read=(key:typeof RELATIVES_GENERATIONS_KEY|typeof FAMILY_LINE_GENERATIONS_KEY)=>{
  const row=rows.find(r=>r.setting_key===key);if(!row)throw new Error('Missing family visibility setting');
  return integerSettingValue(key,row.value);
 };
 const line=read(FAMILY_LINE_GENERATIONS_KEY);
 return {relativesGenerations:read(RELATIVES_GENERATIONS_KEY),lineGenerations:line===settingCatalog[FAMILY_LINE_GENERATIONS_KEY].noLimitValue?null:line};
}
const numberOf=(key:string)=>`(SELECT value::text::int FROM application_settings WHERE setting_key='${key}')`;
/**
 * The same two rows as columns of a statement that needs them, so they are not a trip of their own: `rows` for
 * familyReachOf, and `relatives` and `line` (NULL: no limit) for SQL. Nothing is kept between requests.
 */
export const familyReachColumnsSql=():string=>`(SELECT COALESCE(json_agg(json_build_object('setting_key',setting_key,'value',value)),'[]'::json)
   FROM application_settings WHERE setting_key IN ('${RELATIVES_GENERATIONS_KEY}','${FAMILY_LINE_GENERATIONS_KEY}')) AS rows,
 ${numberOf(RELATIVES_GENERATIONS_KEY)} AS relatives,
 NULLIF(${numberOf(FAMILY_LINE_GENERATIONS_KEY)},${Number(settingCatalog[FAMILY_LINE_GENERATIONS_KEY].noLimitValue)}) AS line`;

@Injectable()
export class ApplicationSettingsService {
 constructor(private readonly db:DatabaseService,private readonly audit:AuditOutboxRepository){}
 private async authorize(userId:string,tx:any) { await requireCurrentSuperAdmin(tx, userId); }
 private dto(row:any):ApplicationSettingDto {
  return {key:row.setting_key,...settingDefinition(row.setting_key),value:settingValue(row.setting_key,row.value),version:row.version,updatedAt:row.updated_at};
 }
 async listWithQuery(userId:string,query:any){allowedFields(query,[]);return this.list(userId);}
 async list(userId:string){return this.db.transaction(async tx=>{
  await this.authorize(userId,tx);const rows=(await tx.query('SELECT * FROM application_settings WHERE setting_key=ANY($1::text[]) ORDER BY setting_key',[Object.keys(settingCatalog)])).rows;
  if(rows.length!==Object.keys(settingCatalog).length)throw new Error('Incomplete application settings');
  const values=rows.map(r=>this.dto(r));
  for(const row of rows)await this.audit.recordAuditIntent({action:'APPLICATION_SETTING_READ',entityType:'APPLICATION_SETTING',entityId:row.id,actorId:userId,newValue:{key:row.setting_key,version:row.version}},tx);
  return values;
 });}
 async update(userId:string,key:string,body:any){const result=await this.db.transaction(async tx=>{
  await this.authorize(userId,tx);settingDefinition(key);allowedFields(body,['value','version','reason']);const value=settingValue(key,body.value),reason=textField(body.reason,'Change reason',1000,10);
  if(!Number.isInteger(body.version)||body.version<1||body.version>2147483647)throw new BadRequestException('Current setting version required');
  await this.assertFamilyReach(tx,key,value);
  const row=(await tx.query('SELECT * FROM application_settings WHERE setting_key=$1 FOR UPDATE',[key])).rows[0];
  if(!row)throw new Error('Missing application setting');if(row.version!==body.version)throw new ConflictException('Setting changed; reload before editing');
  if(JSON.stringify(row.value)===JSON.stringify(value))throw new BadRequestException('Choose a different value');
  const updated=(await tx.query(`UPDATE application_settings SET value=$2,version=version+1,updated_by=$3,reason=$4,updated_at=clock_timestamp()
   WHERE setting_key=$1 RETURNING *`,[key,JSON.stringify(value),userId,reason])).rows[0];
  await this.audit.recordAuditIntent({action:'APPLICATION_SETTING_CHANGED',entityType:'APPLICATION_SETTING',entityId:row.id,actorId:userId,
   oldValue:{key,value:row.value,version:row.version},newValue:{key,value,version:updated.version,reason}},tx);
  return this.dto(updated);
 });return result;}
 async history(userId:string,key:string,query:any):Promise<ApplicationSettingHistoryDto>{return this.db.transaction(async tx=>{
  await this.authorize(userId,tx);settingDefinition(key);allowedFields(query,['before']);
  const before=query.before;
  if(before!==undefined&&(typeof before!=='string'||!/^\d{1,10}$/.test(before)||Number(before)<1||Number(before)>2147483647))throw new BadRequestException('Invalid setting history cursor');
  const setting=(await tx.query('SELECT id FROM application_settings WHERE setting_key=$1',[key])).rows[0];if(!setting)throw new Error('Missing application setting');
  const rows=(await tx.query(`SELECT version,old_value AS "oldValue",new_value AS "newValue",actor_id AS "actorId",reason,changed_at AS "changedAt"
   FROM application_setting_revisions WHERE setting_key=$1 AND ($2::int IS NULL OR version<$2) ORDER BY version DESC LIMIT 51`,[key,before===undefined?null:Number(before)])).rows;
  await this.audit.recordAuditIntent({action:'APPLICATION_SETTING_HISTORY_READ',entityType:'APPLICATION_SETTING',entityId:setting.id,actorId:userId,newValue:{key}},tx);
  return {items:rows.slice(0,50),nextBefore:rows.length>50?rows[49].version:null};
 });}
 async calendarPolicy(tx?:any){
  const rows=(await this.db.query('SELECT setting_key,value,version FROM application_settings WHERE setting_key = ANY($1::text[]) ORDER BY setting_key FOR SHARE',[CALENDAR_POLICY_KEYS],tx)).rows;
  if(rows.length!==CALENDAR_POLICY_KEYS.length)throw new Error('Incomplete calendar settings');
  const values:Record<string,number>={},versions:Record<string,number>={};
  for(const row of rows){values[row.setting_key]=integerSettingValue(row.setting_key,row.value);versions[row.setting_key]=row.version;}
  for(const key of CALENDAR_POLICY_KEYS)if(values[key]===undefined)throw new Error('Missing calendar setting');
  return {maxInvitees:values['calendar.max_invitees'],maxPersons:values['calendar.max_audience_persons'],maxEdges:values['calendar.max_audience_edges'],previewTtlMinutes:values['calendar.preview_ttl_minutes'],versions};
 }
 /**
  * TREE-CIRCLES: how far members see, read on every request so a change counts from the next one.
  * The family line is never narrower than the relatives; null means no limit.
  */
 async familyReach(tx?:PoolClient):Promise<FamilyReach>{
  const rows=(await this.db.query<FamilyReachRow>('SELECT setting_key,value FROM application_settings WHERE setting_key=ANY($1::text[])',[[RELATIVES_GENERATIONS_KEY,FAMILY_LINE_GENERATIONS_KEY]],tx)).rows;
  return familyReachOf(rows);
 }
 /** The two numbers are compared under one lock, so two admins saving at once cannot cross them. */
 private async assertFamilyReach(tx:PoolClient,key:string,value:unknown):Promise<void>{
  const keys=[FAMILY_LINE_GENERATIONS_KEY,RELATIVES_GENERATIONS_KEY] as string[];
  if(!keys.includes(key))return;
  const rows=(await tx.query<{setting_key:string;value:unknown}>('SELECT setting_key,value FROM application_settings WHERE setting_key=ANY($1::text[]) ORDER BY setting_key FOR UPDATE',[keys])).rows;
  const next=(k:string)=>Number(k===key?value:rows.find(r=>r.setting_key===k)?.value);
  const line=next(FAMILY_LINE_GENERATIONS_KEY);
  if(line!==settingCatalog[FAMILY_LINE_GENERATIONS_KEY].noLimitValue&&line<next(RELATIVES_GENERATIONS_KEY))
   throw new BadRequestException('The family line cannot reach fewer generations than relatives');
 }
 /** E2-2 / D-04: transactional checks stay fresh; all reads see other servers’ changes on the next request (AC-BS-SWITCH-1). */
 async bsConversionApproved(tx?:PoolClient):Promise<boolean>{
  const read=async()=>{
   const row=(await this.db.query('SELECT value FROM application_settings WHERE setting_key=$1',[BS_CONVERSION_APPROVED_KEY],tx)).rows[0];
   if(!row)throw new Error('Missing BS conversion gate setting');
   return booleanSettingValue(BS_CONVERSION_APPROVED_KEY,row.value);
  };
  return read();
 }
 /** E3-3/4: branch scope for mutual-consent linking (default ["*"], meaning all branches). */
 async mutualConsentBranches(tx?:PoolClient):Promise<'ALL'|ReadonlySet<string>>{
  const row=(await this.db.query('SELECT value FROM application_settings WHERE setting_key=$1',[MUTUAL_CONSENT_BRANCHES_KEY],tx)).rows[0];
  if(!row)throw new Error('Missing mutual-consent branches setting');
  const parsed=stringArraySettingValue(MUTUAL_CONSENT_BRANCHES_KEY,row.value);
  if(parsed.length===1&&parsed[0]==='*')return 'ALL';
  return new Set(parsed);
 }
 /** E3-3/4: matching auto-propose threshold (doc 15 section 6, default 0.80). */
 async matchingAutoProposeThreshold(tx?:PoolClient):Promise<number>{
  const row=(await this.db.query('SELECT value FROM application_settings WHERE setting_key=$1',[AUTO_PROPOSE_THRESHOLD_KEY],tx)).rows[0];
  if(!row)throw new Error('Missing matching auto-propose threshold setting');
  return numberSettingValue(AUTO_PROPOSE_THRESHOLD_KEY,row.value);
 }
 /** E3-5: post-hoc link sample review deadline in days (7 pilot, 14 GA). */
 async linkSampleReviewDeadlineDays(tx?:PoolClient):Promise<number>{
  const row=(await this.db.query('SELECT value FROM application_settings WHERE setting_key=$1',[SAMPLE_REVIEW_DEADLINE_DAYS_KEY],tx)).rows[0];
  if(!row)throw new Error('Missing link sample review deadline setting');
  return integerSettingValue(SAMPLE_REVIEW_DEADLINE_DAYS_KEY,row.value);
 }
 /** E3-5 / AC-GEN-06-8: whether GA link sampling selector is enabled (default false = 100% pilot). */
 async gaSamplingEnabled(tx?:PoolClient):Promise<boolean>{
  const row=(await this.db.query('SELECT value FROM application_settings WHERE setting_key=$1',[GA_SAMPLING_ENABLED_KEY],tx)).rows[0];
  if(!row)throw new Error('Missing GA link sampling setting');
  return booleanSettingValue(GA_SAMPLING_ENABLED_KEY,row.value);
 }
}
