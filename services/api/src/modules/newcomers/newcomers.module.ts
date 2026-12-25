import { Module } from '@nestjs/common';
import { DatabaseModule } from '../../database/database.module';
import { GenealogyModule } from '../genealogy/genealogy.module';
import { NewcomersController } from './newcomers.controller';
import { NewcomersService } from './newcomers.service';

@Module({
  imports: [DatabaseModule, GenealogyModule],
  controllers: [NewcomersController],
  providers: [NewcomersService],
})
export class NewcomersModule {}
