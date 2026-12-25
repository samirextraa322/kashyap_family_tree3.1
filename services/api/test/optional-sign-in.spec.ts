import { Controller, Get, INestApplication, Module, ServiceUnavailableException, UseGuards } from '@nestjs/common';
import { PassportModule, PassportStrategy } from '@nestjs/passport';
import { JwtService } from '@nestjs/jwt';
import { Test } from '@nestjs/testing';
import { ExtractJwt, Strategy } from 'passport-jwt';
import request = require('supertest');
import { CurrentUser } from '../src/modules/auth/decorators/current-user.decorator';
import { OptionalJwtAuthGuard } from '../src/modules/auth/guards/optional-jwt-auth.guard';

const secret = 'made-up-secret-for-this-test-only-0123456789';

class TestStrategy extends PassportStrategy(Strategy, 'jwt') {
  constructor() {
    super({ jwtFromRequest: ExtractJwt.fromAuthHeaderAsBearerToken(), secretOrKey: secret });
  }
  validate(payload: { sub: string }) {
    if (payload.sub === 'database-busy') throw new ServiceUnavailableException();
    return { id: payload.sub };
  }
}

@Controller()
class PageController {
  @Get('page')
  @UseGuards(OptionalJwtAuthGuard)
  page(@CurrentUser() user?: { id: string }) {
    return { seenBy: user?.id ?? 'visitor' };
  }
}

@Module({ imports: [PassportModule], controllers: [PageController], providers: [TestStrategy] })
class PageModule {}

/** H2: Home said "no relatives" after a while away, because an ended sign-in was answered as a visitor. */
describe('pages open to visitors', () => {
  const jwt = new JwtService({ secret });
  let app: INestApplication;

  beforeAll(async () => {
    app = (await Test.createTestingModule({ imports: [PageModule] }).compile()).createNestApplication();
    await app.init();
  });
  afterAll(() => app.close());

  const open = (token?: string) => {
    const call = request(app.getHttpServer()).get('/page');
    return token ? call.set('Authorization', `Bearer ${token}`) : call;
  };

  it('are open without a sign-in', async () => {
    expect((await open().expect(200)).body).toEqual({ seenBy: 'visitor' });
  });
  it('know a member', async () => {
    expect((await open(jwt.sign({ sub: 'maya' })).expect(200)).body).toEqual({ seenBy: 'maya' });
  });
  it('ask a member with an ended sign-in to renew it', async () => {
    await open(jwt.sign({ sub: 'maya' }, { expiresIn: -5 })).expect(401);
  });
  it('do not take a member for a visitor when the check itself fails', async () => {
    await open(jwt.sign({ sub: 'database-busy' })).expect(503);
  });
});
