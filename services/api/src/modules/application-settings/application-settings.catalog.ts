import {BadRequestException,NotFoundException} from '@nestjs/common';
import {ApplicationSettingKey,ApplicationSettingValue} from '@kashyap/contracts';

const UUID_REGEX = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export const settingCatalog = {
 'calendar.max_invitees': {type:'INTEGER',labelEnglish:'Invitation list size limit',labelNepali:'आमन्त्रित खाताको सीमा',descriptionEnglish:'Most accounts that can be added to a new or updated event invitation list.',descriptionNepali:'नयाँ वा प्रतिस्थापित आमन्त्रण सूचीमा खाताको अधिकतम संख्या।',minimum:1,maximum:100},
 'calendar.max_audience_persons': {type:'INTEGER',labelEnglish:'Event family group size limit',labelNepali:'समूहमा व्यक्तिको सीमा',descriptionEnglish:'Most people that can be included when building an event invitation list from the family tree.',descriptionNepali:'पूर्वजसहित वंशावली समूहको आधारमा देखिने व्यक्तिहरूको अधिकतम संख्या।',minimum:1,maximum:1000},
 'calendar.max_audience_edges': {type:'INTEGER',labelEnglish:'Family link check limit for events',labelNepali:'समूहमा सम्बन्धको सीमा',descriptionEnglish:'Most verified parent-child links used when building an event invitation list.',descriptionNepali:'समूहको आधारमा सुरक्षित प्रमाणित अभिभावक सम्बन्धको अधिकतम संख्या।',minimum:1,maximum:10000},
 'calendar.preview_ttl_minutes': {type:'INTEGER',labelEnglish:'Invitation preview stays valid (minutes)',labelNepali:'समूह पूर्वावलोकनको अवधि',descriptionEnglish:'How many minutes a previewed event invitation list stays valid before you need to refresh it.',descriptionNepali:'नयाँ वंशावली पूर्वावलोकनको अवधि, मिनेटमा।',minimum:1,maximum:10},
 'visibility.relatives_generations': {type:'INTEGER',labelEnglish:'Relatives: how many generations back',labelNepali:'नातेदार: कति पुस्ता माथिसम्म',descriptionEnglish:'Members see relatives who share an ancestor up to this many generations back.',descriptionNepali:'यति पुस्ता माथिसम्म साझा पुर्खा भएका नातेदारलाई सदस्यले देख्छन्।',minimum:1,maximum:5},
 'visibility.family_line_generations': {type:'INTEGER',labelEnglish:'Family line: how many generations back',labelNepali:'वंश: कति पुस्ता माथिसम्म',descriptionEnglish:'Members see the name and generation of distant blood relatives who share an ancestor up to this many generations back, when the person has passed away or chose to show their name.',descriptionNepali:'यति पुस्ता माथिसम्म साझा पुर्खा भएका टाढाका नातेदारको नाम र पुस्ता मात्र देखिन्छ।',minimum:2,maximum:15,noLimitValue:0},
 'calendar.bsConversionApproved': {type:'BOOLEAN',labelEnglish:'Bikram Sambat date conversion',labelNepali:'विक्रम संवत् पात्रो रूपान्तरण स्वीकृत',descriptionEnglish:'Allows Bikram Sambat (BS) dates to be converted for birth dates and BS event reminders once approved and checked.',descriptionNepali:'प्रमाणीकरण र विक्रम संवत् कार्यक्रम रिमाइन्डरका लागि स्वीकृत विक्रम संवत् मिति रूपान्तरण सक्षम गर्छ।'},
 'linking.mutualConsentBranches': {type:'STRING_ARRAY',labelEnglish:'Branches where relatives can link each other',labelNepali:'आपसी सहमति जोडिने शाखाहरू',descriptionEnglish:'Choose which branches allow two relatives to confirm a parent-child link together. Leave empty to turn off everywhere, or choose all branches.',descriptionNepali:'आपसी सहमतिमा अभिभावक-सन्तान जडान खुला गरिएका शाखाहरू।'},
 'matching.autoProposeThreshold': {type:'NUMBER',labelEnglish:'How close a match must be to suggest a link',labelNepali:'स्वचालित प्रस्ताव मिलान सीमा',descriptionEnglish:'Minimum match score (from 0.55 to 0.99) before suggesting a parent-child link automatically.',descriptionNepali:'परिवार खोज्नुहोस् सेवाले आपसी सहमति सम्बन्ध स्वतः प्रस्ताव गर्न आवश्यक न्यूनतम मिलान अंक।',minimum:0.55,maximum:0.99},
 'linking.sampleReviewDeadlineDays': {type:'INTEGER',labelEnglish:'Days to review a sampled family link',labelNepali:'लिङ्क नमूना समीक्षा म्याद (दिन)',descriptionEnglish:'Days before an unchecked family link review is sent up to a Super Admin (for example, 7 during the trial or 14 later).',descriptionNepali:'समीक्षा नभएको आपसी सहमति लिङ्क नमूना सुपर एडमिनकहाँ पुग्ने दिन संख्या।',minimum:1,maximum:30},
 'linking.gaSamplingEnabled': {type:'BOOLEAN',labelEnglish:'Spot-check a sample of new family links',labelNepali:'सामान्य लिङ्क नमूना छनोट सक्रिय',descriptionEnglish:'When on, check 1 in 5 new links at random (plus every close match, cross-branch link, or account under 30 days old). When off, check every new link.',descriptionNepali:'सक्रिय हुँदा २०% अनियमित तथा सीमा नजिक, फरक शाखा वा ३० दिनभन्दा कमको खातामा १००% जाँचिन्छ।'},
} as const;
export const RELATIVES_GENERATIONS_KEY = 'visibility.relatives_generations' as const;
export const FAMILY_LINE_GENERATIONS_KEY = 'visibility.family_line_generations' as const;
export const BS_CONVERSION_APPROVED_KEY = 'calendar.bsConversionApproved' as const;
export const MUTUAL_CONSENT_BRANCHES_KEY = 'linking.mutualConsentBranches' as const;
export const AUTO_PROPOSE_THRESHOLD_KEY = 'matching.autoProposeThreshold' as const;
export const SAMPLE_REVIEW_DEADLINE_DAYS_KEY = 'linking.sampleReviewDeadlineDays' as const;
export const GA_SAMPLING_ENABLED_KEY = 'linking.gaSamplingEnabled' as const;
export function settingDefinition(key:string){
 if(!Object.prototype.hasOwnProperty.call(settingCatalog,key))throw new NotFoundException('Setting unavailable');
 return settingCatalog[key as ApplicationSettingKey];
}
export function settingValue(key:string,value:unknown):ApplicationSettingValue{
 const d=settingDefinition(key);
 if(d.type==='BOOLEAN'){
  if(typeof value!=='boolean')throw new BadRequestException('Value must be a boolean');
  return value;
 }
 if(d.type==='STRING_ARRAY'){
  if(!Array.isArray(value)||value.length>500)throw new BadRequestException('Value must be an array of branch IDs or ["*"]');
  const normalized: string[] = [];
  const seen = new Set<string>();
  for(const item of value){
   if(typeof item!=='string')throw new BadRequestException('Each branch entry must be a string');
   const trimmed = item.trim();
   if(trimmed==='*'){
    if(value.length!==1)throw new BadRequestException('Use ["*"] alone to enable all branches');
    return ['*'];
   }
   if(!UUID_REGEX.test(trimmed))throw new BadRequestException('Each branch entry must be a valid branch UUID or "*"');
   const lower = trimmed.toLowerCase();
   if(seen.has(lower))throw new BadRequestException('Duplicate branch IDs are not allowed');
   seen.add(lower);
   normalized.push(lower);
  }
  return normalized;
 }
 if(d.type==='NUMBER'){
  if(typeof value!=='number'||!Number.isFinite(value)||value<d.minimum||value>d.maximum)throw new BadRequestException(`Value must be a number from ${d.minimum} to ${d.maximum}`);
  return Math.round(value * 10000) / 10000;
 }
 if('noLimitValue' in d&&value===d.noLimitValue)return d.noLimitValue;
 if(typeof value!=='number'||!Number.isInteger(value)||value<d.minimum||value>d.maximum)throw new BadRequestException(`Value must be an integer from ${d.minimum} to ${d.maximum}`);
 return value;
}
export function integerSettingValue(key:string,value:unknown):number{
 const parsed=settingValue(key,value);
 if(typeof parsed!=='number'||!Number.isInteger(parsed))throw new BadRequestException('Value must be an integer');
 return parsed;
}
export function numberSettingValue(key:string,value:unknown):number{
 const parsed=settingValue(key,value);
 if(typeof parsed!=='number')throw new BadRequestException('Value must be a number');
 return parsed;
}
export function booleanSettingValue(key:string,value:unknown):boolean{
 const parsed=settingValue(key,value);
 if(typeof parsed!=='boolean')throw new BadRequestException('Value must be a boolean');
 return parsed;
}
export function stringArraySettingValue(key:string,value:unknown):string[]{
 const parsed=settingValue(key,value);
 if(!Array.isArray(parsed))throw new BadRequestException('Value must be a string array');
 return parsed;
}
