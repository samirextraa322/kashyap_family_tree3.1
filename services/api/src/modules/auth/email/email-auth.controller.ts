import { Body, Controller, ForbiddenException, Get, Header, HttpCode, Post, Req, Res, UseGuards } from '@nestjs/common';
import { Request, Response } from 'express';
import { OtpIngressGuard } from '../guards/otp-ingress.guard';
import { JwtAuthGuard } from '../guards/jwt-auth.guard';
import { CurrentUser, AuthenticatedUser } from '../decorators/current-user.decorator';
import { EmailAuthService } from './email-auth.service';
import { PasswordAuthService, PasswordRateLimitException } from './password-auth.service';
import { PasswordLoginDto, RequestEmailOtpDto, SetEmailPasswordDto, VerifyEmailOtpDto } from './email.dto';

@Controller('auth/email')
@UseGuards(OtpIngressGuard)
export class EmailAuthController {
  constructor(
    private readonly email: EmailAuthService,
    private readonly password: PasswordAuthService,
  ) {}

  @Post('request')
  @Header('Cache-Control', 'no-store')
  @HttpCode(200)
  request(@Body() body: RequestEmailOtpDto, @Req() req: Request) {
    return this.email.request(body.email, req.ip || req.socket.remoteAddress || 'unknown');
  }

  @Post('verify')
  @Header('Cache-Control', 'no-store')
  @HttpCode(200)
  async verify(@Body() body: VerifyEmailOtpDto, @Req() req: Request,
    @Res({ passthrough: true }) res: Response) {
    const session = await this.email.verify(body, req.ip || req.socket.remoteAddress || 'unknown',
      req.headers['user-agent'] || 'unknown');
    if (!('refreshToken' in session)) throw new ForbiddenException('Invalid login purpose');
    return this.browserSession(session, res);
  }

  @Post('native/verify')
  @Header('Cache-Control', 'no-store')
  @HttpCode(200)
  nativeVerify(@Body() body: VerifyEmailOtpDto, @Req() req: Request) {
    if (req.headers.origin || req.headers.referer) throw new ForbiddenException('Browser origin rejected');
    return this.email.verify(body, req.ip || req.socket.remoteAddress || 'unknown',
      req.headers['user-agent'] || 'unknown');
  }

  @Post('link/request')
  @UseGuards(JwtAuthGuard)
  @Header('Cache-Control', 'no-store')
  @HttpCode(200)
  linkRequest(@Body() body: RequestEmailOtpDto, @Req() req: Request,
    @CurrentUser() owner: AuthenticatedUser) {
    return this.email.request(body.email, req.ip || req.socket.remoteAddress || 'unknown', owner);
  }

  @Post('link/verify')
  @UseGuards(JwtAuthGuard)
  @Header('Cache-Control', 'no-store')
  @HttpCode(200)
  linkVerify(@Body() body: VerifyEmailOtpDto, @Req() req: Request,
    @CurrentUser() owner: AuthenticatedUser) {
    return this.email.verify(body, req.ip || req.socket.remoteAddress || 'unknown',
      req.headers['user-agent'] || 'unknown', owner);
  }

  @Post('password/login')
  @Header('Cache-Control', 'no-store')
  @HttpCode(200)
  async passwordLogin(
    @Body() body: PasswordLoginDto,
    @Req() req: Request,
    @Res({ passthrough: true }) res: Response,
  ) {
    if (req.headers.origin || req.headers.referer) throw new ForbiddenException('Browser origin rejected');
    try {
      return await this.password.login(
        body,
        req.ip || req.socket.remoteAddress || 'unknown',
        req.headers['user-agent'] || 'unknown',
      );
    } catch (error) {
      if (error instanceof PasswordRateLimitException) {
        res.setHeader('Retry-After', String(error.retryAfterSeconds));
      }
      throw error;
    }
  }

  /** The portal's sign-in: the same check and the same limit, but the long-lived token goes only into the cookie. */
  @Post('password/web-login')
  @Header('Cache-Control', 'no-store')
  @HttpCode(200)
  async passwordWebLogin(@Body() body: PasswordLoginDto, @Req() req: Request, @Res({ passthrough: true }) res: Response) {
    try {
      return this.browserSession(await this.password.login(body, req.ip || req.socket.remoteAddress || 'unknown',
        req.headers['user-agent'] || 'unknown'), res);
    } catch (error) {
      if (error instanceof PasswordRateLimitException) res.setHeader('Retry-After', String(error.retryAfterSeconds));
      throw error;
    }
  }

  @Get('password')
  @UseGuards(JwtAuthGuard)
  @Header('Cache-Control', 'no-store')
  passwordStatus(@CurrentUser() owner: AuthenticatedUser) {
    return this.password.status(owner);
  }

  @Post('password')
  @UseGuards(JwtAuthGuard)
  @Header('Cache-Control', 'no-store')
  @HttpCode(200)
  async setPassword(
    @Body() body: SetEmailPasswordDto,
    @Req() req: Request,
    @Res({ passthrough: true }) res: Response,
    @CurrentUser() owner: AuthenticatedUser,
  ) {
    try {
      return await this.password.setPassword(
        owner,
        body,
        req.ip || req.socket.remoteAddress || 'unknown',
      );
    } catch (error) {
      if (error instanceof PasswordRateLimitException) {
        res.setHeader('Retry-After', String(error.retryAfterSeconds));
      }
      throw error;
    }
  }

  private browserSession<T extends { refreshToken?: string }>(session: T, res: Response): Omit<T, 'refreshToken'> {
    res.cookie('refreshToken', session.refreshToken, { httpOnly: true,
      secure: ['production', 'staging'].includes(process.env.NODE_ENV || ''),
      sameSite: ['production', 'staging'].includes(process.env.NODE_ENV || '') ? 'strict' : 'lax',
      path: '/', maxAge: 30 * 24 * 60 * 60 * 1000 });
    const { refreshToken: _refreshToken, ...rest } = session;
    return rest;
  }
}
