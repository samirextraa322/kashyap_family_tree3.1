import { Role } from '@kashyap/contracts';
import * as names from '../src/common/names/review-answer';
import * as access from '../src/modules/family-code-join/family-code-join-access';
import { AuthenticatedUser } from '../src/modules/auth';
import { ClaimsService } from '../src/modules/claims/claims.service';
import { ChangeRequestsService } from '../src/modules/change-requests/change-requests.service';
import { FamilyCodeJoinService } from '../src/modules/family-code-join/family-code-join.service';
const actor: AuthenticatedUser = {id:'viewer',phoneNumber:'',sessionId:'fictional',roles:[Role.SUPER_ADMIN],roleAssignments:[],branchIds:[]};
const id='00000000-0000-4000-8000-000000000094';
const summary: names.ReviewAnswerSummary = {name:{en:'Hari Test'},answer:'YES'};
describe('REPORTS-94 authorized already answered detail', () => {
  beforeEach(() => { jest.spyOn(names,'reviewAnswerSummary').mockResolvedValue(summary); });
  afterEach(() => { jest.restoreAllMocks(); });
  it('claim detail returns the known answer after existing authorization', async () => {
    const service=Object.assign(Object.create(ClaimsService.prototype) as object, {
      db:{},claimRepo:{findById:async()=>({id,claimant_user_id:'asker',tier2_decision:'APPROVED',tier2_reviewed_by:'reviewer'})},
      mapToDetailDto:async()=>({id,status:'APPROVED'}),
    }) as unknown as ClaimsService;
    expect(await service.getClaimById(id,actor)).toHaveProperty('alreadyAnswered',summary);
    expect(names.reviewAnswerSummary).toHaveBeenCalledWith({},actor.id,'reviewer','YES',undefined,expect.any(Function));
  });
  it('change detail returns the known answer after existing authorization', async () => {
    const service=Object.assign(Object.create(ChangeRequestsService.prototype) as object, {
      db:{query:async(sql:string)=>({rows:sql.includes('genealogy_change_requests')?[{id,requester_user_id:'asker',status:'APPROVED',reviewed_by:'reviewer'}]:[]})},
      canReadReviewSnapshot:async()=>false,mapToDetailDto:async()=>({id,status:'APPROVED'}),
    }) as unknown as ChangeRequestsService;
    expect(await service.getRequestById(id,actor)).toHaveProperty('alreadyAnswered',summary);
  });
  it('join detail returns the known answer after existing authorization', async () => {
    jest.spyOn(access,'assertAccountActive').mockResolvedValue(undefined);
    jest.spyOn(access,'canAdministerJoinRequest').mockResolvedValue(true);
    const client={query:async()=>({rows:[{id,kind:'ADD_SELF',account_id:'asker',family_id:id,status:'APPROVED',decided_by:'reviewer'}]})};
    const service=Object.assign(Object.create(FamilyCodeJoinService.prototype) as object, {
      db:{transaction:async(fn:(tx:typeof client)=>Promise<unknown>)=>fn(client)},loadRequestDto:async()=>({id,status:'APPROVED'}),
    }) as unknown as FamilyCodeJoinService;
    expect(await service.adminDetail(actor,id)).toHaveProperty('alreadyAnswered',summary);
  });
});
