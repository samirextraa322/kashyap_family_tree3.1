export const CHAT_ATTACHMENT_MAX_BYTES=5*1024*1024;
export const CHAT_ATTACHMENT_MIME_TYPES=['image/png','image/jpeg','image/webp','application/pdf','audio/mp4'] as const;
/** Voice messages are AAC in an .m4a file: smaller limits than pictures and documents. */
export const CHAT_AUDIO_MIME_TYPE='audio/mp4';
export const CHAT_AUDIO_MAX_BYTES=2*1024*1024;
export const CHAT_VOICE_MAX_SECONDS=300;
const AUDIO_BRANDS=['M4A ','M4B ','mp41','mp42','isom','iso2'];
/** Magic-byte check shared by the inline path and the upload-intent path (MSG-03). */
export function matchesMagicBytes(mimeType:string,buffer:Buffer):boolean{
 switch(mimeType){
  case 'image/png':return buffer.subarray(0,8).equals(Buffer.from([137,80,78,71,13,10,26,10]));
  case 'image/jpeg':return buffer[0]===255&&buffer[1]===216&&buffer[2]===255;
  case 'image/webp':return buffer.toString('ascii',0,4)==='RIFF'&&buffer.toString('ascii',8,12)==='WEBP';
  case 'application/pdf':return buffer.toString('ascii',0,5)==='%PDF-';
  case 'audio/mp4':return buffer.toString('ascii',4,8)==='ftyp'&&AUDIO_BRANDS.includes(buffer.toString('ascii',8,12));
  default:return false;
 }
}
