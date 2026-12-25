import { Controller, Get, UseGuards } from '@nestjs/common';
import { CurrentUser, JwtAuthGuard, type AuthenticatedUser } from '../auth';
import { NewlyJoinedService } from './newly-joined.service';

@Controller('chat/newly-joined')
@UseGuards(JwtAuthGuard)
export class NewlyJoinedController {
  constructor(private readonly service: NewlyJoinedService) {}

  @Get()
  list(@CurrentUser() user: AuthenticatedUser) {
    return this.service.list(user);
  }
}
