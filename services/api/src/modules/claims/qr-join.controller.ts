import { Body, CanActivate, Controller, ForbiddenException, Get, Header, HttpCode, Injectable, Param, Post, Req, UseGuards } from '@nestjs/common';
import { Throttle } from '@nestjs/throttler';
import type { Request } from 'express';
import { assertQrJoinEnabled } from '../../platform/config/qr-join';
import { AuthenticatedUser, CurrentUser, JwtAuthGuard } from '../auth';
import { QrJoinService } from './qr-join.service';

/** Off means the routes do not exist, for anybody. */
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

  @Post('accept')
  @HttpCode(200)
  @Header('Cache-Control', 'no-store')
  @Throttle({ default: { limit: 5, ttl: 60000 } })
  accept(@Req() req: Request, @Body() body: unknown) {
    appOnly(req);
    return this.qr.accept(body, { ip: req.ip || req.socket.remoteAddress || 'unknown', userAgent: req.headers['user-agent'] || 'unknown' });
  }
}

@Controller('qr-join')
@UseGuards(QrJoinSwitch, JwtAuthGuard)
export class QrJoinMemberController {
  constructor(private readonly qr: QrJoinService) {}

  @Get('me')
  @Header('Cache-Control', 'private, no-store')
  me(@CurrentUser() actor: AuthenticatedUser) {
    return this.qr.me(actor);
  }

  @Post('member/open')
  @HttpCode(200)
  @Header('Cache-Control', 'private, no-store')
  @Throttle({ default: { limit: 10, ttl: 60000 } })
  open(@CurrentUser() actor: AuthenticatedUser, @Body() body: unknown) {
    return this.qr.previewForMember(actor, body);
  }

  @Post('member/accept')
  @HttpCode(200)
  @Header('Cache-Control', 'private, no-store')
  @Throttle({ default: { limit: 5, ttl: 60000 } })
  accept(@CurrentUser() actor: AuthenticatedUser, @Body() body: unknown) {
    return this.qr.acceptForMember(actor, body);
  }

  @Post('codes')
  @Header('Cache-Control', 'private, no-store')
  @Throttle({ default: { limit: 10, ttl: 60000 } })
  show(@CurrentUser() actor: AuthenticatedUser, @Body() body: unknown) {
    return this.qr.show(actor, body);
  }

  @Get('codes/:id')
  @Header('Cache-Control', 'private, no-store')
  status(@CurrentUser() actor: AuthenticatedUser, @Param('id') id: string) {
    return this.qr.status(actor, id);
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
