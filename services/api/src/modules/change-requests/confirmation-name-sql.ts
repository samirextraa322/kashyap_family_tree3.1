import { nameKeys } from '@kashyap/localization';

const literal=(value:string):string=>`'${value.replaceAll("'","''")}'`;
const consonants='कखगघङचछजझञटठडढणतथदधनपफबभमयरलवशषसह';
const signs:Readonly<Record<string,string>>={'ा':'a','ि':'i','ी':'i','ु':'u','ू':'u','ृ':'ri','े':'e','ै':'ai','ो':'o','ौ':'au','ं':'n','ँ':'n'};
const maps=()=>{
  const rows:Array<[string,string,boolean]>=[];
  for(const char of consonants)rows.push([char,nameKeys(char).nameKey,true]);
  for(const char of 'अआइईउऊऋएऐओऔ')rows.push([char,nameKeys(char).nameKey,false]);
  for(const [char,key] of Object.entries(signs))rows.push([char,key,false]);
  for(const char of 'āáàâäīíìîïūúùûüēéèêëōóòôöṛṝḷḹṃṁḥṅñṇṭḍśṣç')rows.push([char,nameKeys(char).nameKey,false]);
  rows.push(['\ue000','ksh',true],['\ue001','tr',true],['\ue002','gy',true]);
  return rows.map(([char,key,consonant])=>`(${literal(char)},${literal(key)},${consonant})`).join(',');
};
const replacements=(sql:string,pairs:ReadonlyArray<readonly [string,string]>)=>pairs.reduce((value,[from,to])=>`replace(${value},${literal(from)},${literal(to)})`,sql);
const spelling:ReadonlyArray<readonly [string,string]>=[['shh','s'],['sh','s'],['aa','a'],['ee','i'],['oo','u'],['ii','i'],['w','b'],['v','b']];
const phonetic:ReadonlyArray<readonly [string,string]>=[['kh','k'],['gh','g'],['chh','ch'],['jh','j'],['th','t'],['dh','d'],['bh','b']];
/** SQL projection of translit.v1 name keys for unsent additions' duplicate checks.
 * Source columns: id (text), raw (text). No function or schema is installed. */
export function confirmationNameKeysSql(source:string):string {
  const clean=replacements("translate(lower(token),'क़ख़ग़ज़ड़ढ़फ़य़़‌‍','कखगजडढफय')",[['क्ष','\ue000'],['त्र','\ue001'],['ज्ञ','\ue002']]);
  const phoneticKey=replacements('key',phonetic);
  const withoutSchwa="CASE WHEN ph ~ '[^aeiou]a$' THEN left(ph,-1) ELSE ph END";
  // The token spellings here are translit.v1's token keys, before honorific removal.
  const dropped=['sri','sri','sri','sri','smt','srimati','late','sb','sbargiy','ji','ji','babu','dr'];
  return `WITH source AS MATERIALIZED (${source}), mapping(ch,key,consonant) AS (VALUES ${maps()}),
    tokens AS (
      SELECT id,raw,token,n,${clean} AS cleaned FROM source
      CROSS JOIN LATERAL regexp_split_to_table(regexp_replace(translate(raw,'-_','  '),'[^[:alpha:][:space:]̀-ͯऀ-ॿ]','','g'),'[[:space:]]+') WITH ORDINALITY t(token,n)),
    spelled AS (
      SELECT id,raw,n,${replacements("regexp_replace(string_agg(CASE WHEN m.consonant THEN m.key||CASE WHEN i=length(cleaned) OR substring(cleaned,i+1,1)='्' OR substring(cleaned,i+1,1)=ANY(ARRAY['ा','ि','ी','ु','ू','ृ','े','ै','ो','ौ']) THEN '' ELSE 'a' END WHEN m.key IS NOT NULL THEN m.key WHEN ascii(substring(cleaned,i,1)) BETWEEN 2304 AND 2431 THEN '' ELSE substring(cleaned,i,1) END,'' ORDER BY i),'[^a-z]','','g')",spelling)} AS key
      FROM tokens CROSS JOIN LATERAL generate_series(1,length(cleaned)) i LEFT JOIN mapping m ON m.ch=substring(cleaned,i,1) GROUP BY id,raw,n),
    kept AS (SELECT *,row_number() OVER(PARTITION BY id,raw ORDER BY n) AS pos,count(*) OVER(PARTITION BY id,raw) AS total
      FROM spelled WHERE key<>'' AND key<>ALL(ARRAY[${dropped.map(literal).join(',')}])),
    sounding AS (SELECT *,${phoneticKey} AS ph FROM kept WHERE key<>'kumari' OR pos>=GREATEST(total-1,1)),
    finished AS (SELECT *,CASE WHEN length(${withoutSchwa})>1 AND right(${withoutSchwa},1)='y' THEN left(${withoutSchwa},-1)||'i' ELSE ${withoutSchwa} END AS sound,
      row_number() OVER(PARTITION BY id,raw ORDER BY n) AS ix,count(*) OVER(PARTITION BY id,raw) AS size FROM sounding)
    SELECT id,raw,string_agg(key,' ' ORDER BY n) AS nk,string_agg(sound,' ' ORDER BY n) AS pk,
      string_agg(key,' ' ORDER BY n) FILTER(WHERE size=1 OR ix<size) AS gk,
      string_agg(sound,' ' ORDER BY n) FILTER(WHERE size=1 OR ix<size) AS gp,
      COALESCE(max(key) FILTER(WHERE size>1 AND ix=size),'') AS fk,COALESCE(max(sound) FILTER(WHERE size>1 AND ix=size),'') AS fp
    FROM finished GROUP BY id,raw`;
}
