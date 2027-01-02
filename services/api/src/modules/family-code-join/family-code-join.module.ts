import { GenealogyModule } from '../genealogy/genealogy.module';
import { Module } from '@nestjs/common';
import { ChatModule } from '../chat/chat.module';
import { FamilyCodeJoinController } from './family-code-join.controller';
import { FamilyCodeJoinReminderService } from './family-code-join-reminders.service';
import { FamilyCodeJoinService } from './family-code-join.service';

@Module({
  imports: [ChatModule, GenealogyModule],
  controllers: [FamilyCodeJoinController],
  providers: [FamilyCodeJoinService, FamilyCodeJoinReminderService],
  exports: [FamilyCodeJoinService],
})
export class FamilyCodeJoinModule {}
