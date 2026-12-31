import { readFileSync } from 'fs';
import { join } from 'path';
import { loadAppConfig } from '../src/platform/config/app-config';
import { chatChannelPrefix, chatTypingKey } from '../src/modules/chat/chat-events';
import { EmailAuthController } from '../src/modules/auth/email/email-auth.controller';
import { RedisService } from '../src/redis/redis.service';
const root = join(__dirname, '../../..');
const read = (p: string) => readFileSync(join(root, p), 'utf8');
describe('SETTINGS review regression', () => {
 const saved = {...process.env};
 afterEach(() => {process.env = {...saved};});
 it('1: reserves HTTP capacity with a small main pool', () => {
  expect(loadAppConfig({DB_POOL_MAX:'4'}).push.maxParallelBatches).toBe(1);
  expect(loadAppConfig({DB_POOL_MAX:'4',PUSH_MAX_PARALLEL_BATCHES:'2'}).push.maxParallelBatches).toBe(2);
 });
 it.each(['FAMILY_BRANCHES_ENABLED','FAMILY_CODE_JOIN_ENABLED','FAMILY_CODE_TREE_HIDE_MINORS','FAMILY_DISTANT_JOIN_ENABLED','API_DOCS_ENABLED','SEED_REFERENCE_BRANCHES'])('10: validates %s at boot with a clear variable name', flag => {
  expect(() => loadAppConfig({[flag]:'yes'})).toThrow(flag);
  expect(() => loadAppConfig({[flag]:'true'})).not.toThrow();
  expect(() => loadAppConfig({[flag]:'false'})).not.toThrow();
 });
 it('4: URL-only chat keys have a stable namespace', () => {
  delete process.env.DB_NAME; process.env.DATABASE_URL='postgresql://example:example@localhost/fictional';
  expect(chatChannelPrefix()).toBe('chat:fictional:conv:');
  expect(chatTypingKey('c')).toBe('chat:typing:fictional:c');
  process.env.DB_NAME='staging-namespace';
  expect(chatChannelPrefix()).toBe('chat:staging-namespace:conv:');
  expect(chatTypingKey('c')).toBe('chat:typing:staging-namespace:c');
 });
 it('2: staging email/password sessions use secure strict cookies', () => {
  process.env.NODE_ENV='staging';
  const cookie=jest.fn();
  const controller=new EmailAuthController(...([] as unknown as ConstructorParameters<typeof EmailAuthController>));
  (controller as unknown as {browserSession(s:unknown,r:unknown):unknown}).browserSession({refreshToken:'fictional'}, {cookie});
  expect(cookie).toHaveBeenCalledWith('refreshToken','fictional',expect.objectContaining({secure:true,sameSite:'strict'}));
 });
 it('2: staging forbids Redis FLUSHALL', async () => {
  process.env.NODE_ENV='staging';
  await expect(new RedisService().flushall()).rejects.toThrow(/forbidden/i);
 });
 it('9: the checked-in Gradle cap fits the small machine without CI rewriting it', () => {
  expect(read('apps/mobile/android/gradle.properties')).toContain('org.gradle.jvmargs=-Xmx3G -XX:MaxMetaspaceSize=1G -XX:ReservedCodeCacheSize=256m');
  expect(read('.github/workflows/ci.yml')).not.toContain("sed -i 's/^org.gradle.jvmargs");
  expect(read('.github/workflows/dev-preview.yml')).not.toContain("-Dorg.gradle.jvmargs=");
 });
});

describe('SETTINGS 13 Docker proxy build contract',()=>{
 it('accepts /backend only with a valid HTTPS ADMIN_API_ORIGIN, and keeps direct HTTPS builds',()=>{
  const source=read('infra/docker/admin.Dockerfile');
  const script=/RUN node -e "([^"]+)"/.exec(source)![1];
  const validate=new Function('process',script);
  expect(()=>validate({env:{NEXT_PUBLIC_API_URL:'/backend',ADMIN_API_ORIGIN:'https://api.example.invalid'}})).not.toThrow();
  expect(()=>validate({env:{NEXT_PUBLIC_API_URL:'https://api.example.invalid'}})).not.toThrow();
  for(const origin of [undefined,'http://api.example.invalid','https://api.example.invalid/path','https://user@api.example.invalid','https://api.example.invalid?x=1']) {
   expect(()=>validate({env:{NEXT_PUBLIC_API_URL:'/backend',ADMIN_API_ORIGIN:origin}})).toThrow();
  }
  expect(source).toContain('ARG ADMIN_API_ORIGIN');
  expect(source).toContain('ENV ADMIN_API_ORIGIN=${ADMIN_API_ORIGIN}');
 });
});
