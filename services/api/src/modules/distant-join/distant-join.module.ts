import { Module } from '@nestjs/common';
import { DatabaseModule } from '../../database/database.module';
import { AuthModule } from '../auth/auth.module';
import { ChangeRequestsModule } from '../change-requests/change-requests.module';
import { ChatModule } from '../chat/chat.module';
import { GenealogyModule } from '../genealogy/genealogy.module';
import { ProfileModule } from '../profile/profile.module';
import { DistantJoinController } from './distant-join.controller';
import { DistantJoinService } from './distant-join.service';

@Module({
  imports: [DatabaseModule, AuthModule, GenealogyModule, ProfileModule, ChangeRequestsModule, ChatModule],
  controllers: [DistantJoinController],
  providers: [DistantJoinService],
  exports: [DistantJoinService],
})
export class DistantJoinModule {}
