import {GenealogyController} from '../src/modules/genealogy/genealogy.controller';
import {EvaluatePersonDto} from '@kashyap/contracts';
import { BranchGuard } from '../src/modules/auth/guards/branch.guard';
import { PersonRepository } from '../src/database/repositories/person.repository';
import { ExecutionContext, BadRequestException, NotFoundException } from '@nestjs/common';
import { Role,NotificationPreferencesDto } from '@kashyap/contracts';
import { normalizeEmail } from '../src/modules/auth/email/email-auth.service';
import { ProfileService } from '../src/modules/profile/profile.service';

describe('R12 neutral refusals and reference validation',()=>{
 it('T01: missing email is a client refusal, never an internal exception',()=>{
  expect(()=>normalizeEmail(undefined as unknown as string)).toThrow(BadRequestException);
 });
 it('T01: preference reference fields refuse before any SQL',async()=>{
  const query=jest.fn();
  const service={db:{query},appConfig:{severalFamilies:{enabled:true,backfillsReady:true}}} as unknown as ProfileService;
  await expect(ProfileService.prototype.updateNotificationPreferences.call(service,'fictional',{personId:'foreign'} as unknown as NotificationPreferencesDto)).rejects.toBeInstanceOf(BadRequestException);
  expect(query).not.toHaveBeenCalled();
 });
 it('T01: malformed duplicate references refuse before scoring',async()=>{
  const evaluateProposedPerson=jest.fn().mockResolvedValue([]);
  const controller=Object.create(GenealogyController.prototype) as GenealogyController;
  Object.assign(controller,{duplicateService:{evaluateProposedPerson}});
  await expect(controller.evaluateDuplicates({personId:'foreign'} as unknown as EvaluatePersonDto,{id:'fictional',sessionId:'fictional',phoneNumber:'',roles:[Role.VERIFIED_MEMBER],branchIds:[],roleAssignments:[]})).rejects.toBeInstanceOf(BadRequestException);
  expect(evaluateProposedPerson).not.toHaveBeenCalled();
 });
 it('T02: missing target errors do not echo guessed IDs',async()=>{
  const repo={findById:jest.fn().mockResolvedValue(undefined)} as unknown as PersonRepository;
  const guard=new BranchGuard(repo);
  const responses:unknown[]=[];
  for(const id of ['11111111-1111-4111-8111-111111111111','22222222-2222-4222-8222-222222222222']){
   const context={switchToHttp:()=>({getRequest:()=>({params:{id},user:{roles:[Role.BRANCH_ADMIN]}})})} as unknown as ExecutionContext;
   try{await guard.canActivate(context);throw new Error('Expected refusal');}catch(error){expect(error).toBeInstanceOf(NotFoundException);responses.push((error as NotFoundException).getResponse());}
  }
  expect(responses[0]).toEqual(responses[1]);
 });
});
