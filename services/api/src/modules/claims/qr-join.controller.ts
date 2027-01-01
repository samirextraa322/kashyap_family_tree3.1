import { Body, CanActivate, Controller, ForbiddenException, Get, Header, HttpCode, Injectable, Optional, Param, Post, Req, UseGuards } from '@nestjs/common';
import { AccountRateLimiterService } from '../../redis/redis.module';
import { Throttle } from '@nestjs/throttler';
import type { Request } from 'express';
import { assertQrJoinEnabled } from '../../platform/config/qr-join';
import { AuthenticatedUser, CurrentUser, JwtAuthGuard } from '../auth';
import { QrJoinService } from './qr-join.service';
import { QrJoinedService } from './qr-joined.service';

/** Off means nobody new joins by a code: those routes do not exist. What was already joined can still be seen, undone and stopped. */
@Injectable()
export class QrJoinSwitch implements CanActivate {
  canActivate(): boolean {
    assertQrJoinEnabled();
    return true;
  }
}

/** The routes that sign somebody in are for the app alone, never a web page. */
const appOnly = (req: Request): void => {
  if (req.headers.origin || req.headers.referer) throw new ForbiddenException('Browser origin rejected');
};

/**
 * Signed out. The secret on the screen is the only proof, so both are limited hard per network address, and it
 * is only ever read from a request body.
 */
@Controller('qr-join')
@UseGuards(QrJoinSwitch)
export class QrJoinController {
  constructor(private readonly qr: QrJoinService) {}

  /** Lets the first page offer the scanner only where the server has it on. */
  @Get()
  @Header('Cache-Control', 'no-store')
  on() {
    return { on: true };
  }

  @Post('open')
  @HttpCode(200)
  @Header('Cache-Control', 'no-store')
  @Throttle({ default: { limit: 10, ttl: 60000 } })
  open(@Req() req: Request, @Body() body: unknown) {
    appOnly(req);
    return this.qr.preview(body);
  }

  /** Only asks: the inviter must say that the number on both phones is the same. */
  @Post('ask')
  @HttpCode(200)
  @Header('Cache-Control', 'no-store')
  @Throttle({ default: { limit: 5, ttl: 60000 } })
  ask(@Req() req: Request, @Body() body: unknown) {
    appOnly(req);
    return this.qr.ask(body);
  }

  /** Asked again every few seconds while the inviter looks. */
  @Post('finish')
  @HttpCode(200)
  @Header('Cache-Control', 'no-store')
  @Throttle({ default: { limit: 60, ttl: 60000 } })
  finish(@Req() req: Request, @Body() body: unknown) {
    appOnly(req);
    return this.qr.finish(body, { ip: req.ip || req.socket.remoteAddress || 'unknown', userAgent: req.headers['user-agent'] || 'unknown' });
  }

  /** The scanning phone stopped waiting, proven by its own request token. */
  @Post('stop')
  @HttpCode(200)
  @Header('Cache-Control', 'no-store')
  @Throttle({ default: { limit: 20, ttl: 60000 } })
  stop(@Req() req: Request, @Body() body: unknown) {
    appOnly(req);
    return this.qr.stop(body);
  }
}

@Controller('qr-join')
@UseGuards(JwtAuthGuard)
export class QrJoinMemberController {
  constructor(private readonly qr: QrJoinService, private readonly joined: QrJoinedService, @Optional() private readonly rateLimiter?: AccountRateLimiterService) {}

  @Get('me')
  @Header('Cache-Control', 'private, no-store')
  me(@CurrentUser() actor: AuthenticatedUser) {
    return this.joined.me(actor);
  }

  @Get('joins')
  @Header('Cache-Control', 'private, no-store')
  joins(@CurrentUser() actor: AuthenticatedUser) {
    return this.joined.recent(actor);
  }

  @Post('joins/:id/confirm')
  @HttpCode(200)
  confirm(@CurrentUser() actor: AuthenticatedUser, @Param('id') id: string) {
    return this.joined.confirm(actor, id);
  }

  @Post('emails/:id/stop')
  @HttpCode(200)
  stopEmail(@CurrentUser() actor: AuthenticatedUser, @Param('id') id: string) {
    return this.joined.stopEmail(actor, id);
  }

  @Post('member/open')
  @UseGuards(QrJoinSwitch)
  @HttpCode(200)
  @Header('Cache-Control', 'private, no-store')
  @Throttle({ default: { limit: 10, ttl: 60000 } })
  async open(@CurrentUser() actor: AuthenticatedUser, @Body() body: unknown) {
    const work = () => this.qr.previewForMember(actor, body);
    return (this.rateLimiter ? this.rateLimiter.run('invitesAndJoins', actor.id, work) : work());
  }

  @Post('member/ask')
  @UseGuards(QrJoinSwitch)
  @HttpCode(200)
  @Header('Cache-Control', 'private, no-store')
  @Throttle({ default: { limit: 5, ttl: 60000 } })
  ask(@CurrentUser() actor: AuthenticatedUser, @Body() body: unknown) {
    return this.qr.askAsMember(actor, body);
  }

  @Post('member/finish')
  @UseGuards(QrJoinSwitch)
  @HttpCode(200)
  @Header('Cache-Control', 'private, no-store')
  @Throttle({ default: { limit: 60, ttl: 60000 } })
  finish(@CurrentUser() actor: AuthenticatedUser, @Body() body: unknown) {
    return this.qr.finishAsMember(actor, body);
  }

  @Post('member/stop')
  @UseGuards(QrJoinSwitch)
  @HttpCode(200)
  @Header('Cache-Control', 'private, no-store')
  @Throttle({ default: { limit: 20, ttl: 60000 } })
  stop(@CurrentUser() actor: AuthenticatedUser, @Body() body: unknown) {
    return this.qr.stopAsMember(actor, body);
  }

  @Post('codes')
  @UseGuards(QrJoinSwitch)
  @Header('Cache-Control', 'private, no-store')
  @Throttle({ default: { limit: 10, ttl: 60000 } })
  async show(@CurrentUser() actor: AuthenticatedUser, @Body() body: unknown) {
    const work = () => this.qr.show(actor, body);
    return (this.rateLimiter ? this.rateLimiter.run('invitesAndJoins', actor.id, work) : work());
  }

  @Get('codes/:id')
  @Header('Cache-Control', 'private, no-store')
  status(@CurrentUser() actor: AuthenticatedUser, @Param('id') id: string) {
    return this.qr.status(actor, id);
  }

  @Post('codes/:id/answer')
  @UseGuards(QrJoinSwitch)
  @HttpCode(200)
  @Header('Cache-Control', 'private, no-store')
  answer(@CurrentUser() actor: AuthenticatedUser, @Param('id') id: string, @Body() body: unknown) {
    return this.qr.answer(actor, id, body);
  }

  @Post('codes/:id/cancel')
  @HttpCode(200)
  cancel(@CurrentUser() actor: AuthenticatedUser, @Param('id') id: string) {
    return this.qr.cancel(actor, id);
  }

  @Post('codes/:id/undo')
  @HttpCode(200)
  undo(@CurrentUser() actor: AuthenticatedUser, @Param('id') id: string) {
    return this.qr.undo(actor, id);
  }
}
