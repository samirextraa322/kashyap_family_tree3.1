import { Body, Controller, Delete, Get, Header, Optional, Param, Post, Query, Res, UseGuards } from '@nestjs/common';
import type { Response } from 'express';
import { AuthenticatedUser, CurrentUser, JwtAuthGuard } from '../auth';
import { ProfileService } from '../profile';
import { AccountRateLimiterService } from '../../redis/redis.module';

/** Family pictures also work for the single-family app; no several/start switch. */
@Controller('families/:familyId/picture')
@UseGuards(JwtAuthGuard)
export class FamilyPictureController {
  constructor(private readonly profile: ProfileService, @Optional() private readonly rateLimiter?: AccountRateLimiterService) {}
  @Post()
  @Header('Cache-Control','private, no-store')
  async upload(@CurrentUser() user:AuthenticatedUser,@Param('familyId') id:string,@Body() body:unknown) {
    const work = () => this.profile.uploadFamilyPicture(user.id,id,body);
    return (this.rateLimiter ? this.rateLimiter.run('uploads', user.id, work) : work());
  }
  @Delete()
  @Header('Cache-Control','private, no-store')
  remove(@CurrentUser() user:AuthenticatedUser,@Param('familyId') id:string) {
    return this.profile.removeFamilyPicture(user.id,id);
  }
  @Get()
  @Header('Cache-Control','private, no-store')
  async read(@CurrentUser() user:AuthenticatedUser,@Param('familyId') id:string,@Query('assetId') assetId:string,@Query('variant') variant:string,@Res() res:Response) {
    const file=await this.profile.getFamilyPicture(user.id,id,assetId,variant??'display');
    res.setHeader('Cache-Control','private, no-store');
    res.setHeader('Content-Type',file.mimeType);
    res.setHeader('X-Content-Type-Options','nosniff');
    res.setHeader('Content-Disposition',`attachment; filename="${file.fileName}"`);
    res.send(file.buffer);
  }
}
