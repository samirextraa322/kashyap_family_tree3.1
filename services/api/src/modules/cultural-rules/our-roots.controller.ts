import { Body, Controller, Get, Header, Param, Post, UseGuards } from '@nestjs/common';
import { CurrentUser, JwtAuthGuard, type AuthenticatedUser } from '../auth';
import { OurRootsService } from './our-roots.service';

const PRIVATE = 'private, no-store';

/** The viewer's own line, and what their own branch or gotra wrote about itself. */
@Controller('our-roots')
@UseGuards(JwtAuthGuard)
export class OurRootsController {
  constructor(private readonly roots: OurRootsService) {}

  @Get() @Header('Cache-Control', PRIVATE) page(@CurrentUser() u: AuthenticatedUser) { return this.roots.page(u); }
  @Get('coverage') @Header('Cache-Control', PRIVATE) coverage(@CurrentUser() u: AuthenticatedUser) { return this.roots.coverage(u); }
  @Post('texts') @Header('Cache-Control', PRIVATE) write(@CurrentUser() u: AuthenticatedUser, @Body() b: Record<string, unknown>) {
    return this.roots.write(u, b);
  }
  @Post('texts/:id') @Header('Cache-Control', PRIVATE) rewrite(@Param('id') id: string, @CurrentUser() u: AuthenticatedUser, @Body() b: Record<string, unknown>) {
    return this.roots.rewrite(id, u, b);
  }
  @Post('texts/:id/withdraw') @Header('Cache-Control', PRIVATE) withdraw(@Param('id') id: string, @CurrentUser() u: AuthenticatedUser) {
    return this.roots.withdraw(id, u);
  }
}
