import {
  RequestOtpDto,
  RequestOtpResponse,
  VerifyOtpDto,
  AuthSessionDto,
  RefreshTokenDto,
  LogoutDto,
  UserAccountDto,
  PersonDetailDto,
  TreeNodeDto,
  PersonSearchQueryDto,
  PersonSearchResponseDto,
  AdminCreatePersonDto,
  AdminUpdatePersonDto,
  AdminArchivePersonDto,
  EvaluatePersonDto,
  DuplicateCandidateDto,
  DuplicateCandidateQueryDto,
  DuplicateCompareDto,
  ResolveDuplicateCandidateDto,
  MergePersonsDto,
  MergeResultDto,
  GenealogyExportQueryDto,
  GenealogyExportDto,
  ParentType,
  SpouseStatus,
  ClaimDetailDto,
  ClaimDisputeDetailDto,
  ResolveClaimDisputeDto,
  ChangeRequestDetailDto,
  FamilyApprovalDto,
  FamilyApprovalResultDto,
  CalendarEventDetailDto,
  UpdateProfileDto,
  PrivacySettingsDto,
  NotificationPreferencesDto,
  IssuePersonInvitationDto,
  PersonInvitationReceiptDto,
  MyFamiliesDto,
} from '@kashyap/contracts';
import { apiFetch, signedInToken } from './session';

const API_BASE = process.env.NEXT_PUBLIC_API_URL || 'http://127.0.0.1:3000';

export class ApiError extends Error {
  constructor(
    public status: number,
    public code: string | undefined,
    message: string,
    public blockers?: Record<string, number>,
    /** The whole refusal, for a page that offers the next step. */
    public details?: Record<string, unknown>,
  ) {
    super(message);
  }
}

export class SessionRefreshError extends Error {
  constructor(public status:number,message:string){super(message);}
}

export class ApiClient {
  /** A JSON call to the API that keeps the server's status and error code for the page to explain. */
  static async json<T>(path: string, token: string, method = 'GET', body?: unknown): Promise<T> {
    const response = await apiFetch(`${API_BASE}${path}`, {
      method, headers: this.getHeaders(token), credentials: 'include', cache: 'no-store',
      ...(body === undefined ? {} : { body: JSON.stringify(body) }),
    });
    const data = await response.json().catch(() => ({}));
    if (!response.ok) throw new ApiError(response.status, data.errorCode, data.message || 'That did not work. Try again.', undefined, data);
    return data as T;
  }

  static async issuePersonInvitation(body: IssuePersonInvitationDto, token: string): Promise<PersonInvitationReceiptDto> {
    return this.personInvitationRequest('', body, token);
  }

  static async revokePersonInvitation(id: string, reason: string, token: string): Promise<{ id: string; revoked: boolean }> {
    return this.personInvitationRequest(`/${encodeURIComponent(id)}/revoke`, { reason }, token);
  }

  static async listPendingPersonInvitations(personId: string, token: string): Promise<PersonInvitationReceiptDto[]> {
    const response = await apiFetch(`${API_BASE}/person-invitations/person/${encodeURIComponent(personId)}`, {
      headers: this.getHeaders(token), credentials: 'include', cache: 'no-store',
    });
    if (!response.ok) throw new SessionRefreshError(response.status, 'Pending invitations could not be loaded');
    return response.json();
  }

  private static async personInvitationRequest<T>(path: string, body: unknown, token: string): Promise<T> {
    const response = await apiFetch(`${API_BASE}/person-invitations${path}`, {
      method: 'POST', headers: this.getHeaders(token), credentials: 'include',
      cache: 'no-store', body: JSON.stringify(body),
    });
    if (!response.ok) throw new SessionRefreshError(response.status, 'Invitation action was not confirmed');
    return response.json();
  }

  static async calendarRecurrences<T>(path:string,token:string,method='GET',body?:unknown):Promise<T>{
    const response=await apiFetch(`${API_BASE}/calendar/recurrences${path}`,{method,headers:this.getHeaders(token),credentials:'include',cache:'no-store',...(body===undefined?{}:{body:JSON.stringify(body)})});
    const data=await response.json();if(!response.ok)throw new SessionRefreshError(response.status,data.message||'Recurring reminder request failed');return data;
  }

  static async genealogyImports<T>(path:string,token:string,method='GET',body?:unknown):Promise<T>{
    const response=await apiFetch(`${API_BASE}/admin/genealogy-imports${path}`,{method,headers:this.getHeaders(token),credentials:'include',cache:'no-store',...(body===undefined?{}:{body:JSON.stringify(body)})});
    const data=await response.json().catch(()=>({}));if(!response.ok)throw new ApiError(response.status,data.errorCode,data.message||'Genealogy staging request failed',data.blockers);return data;
  }

  static async branchAdministration<T>(path:string,token:string,method='GET',body?:unknown):Promise<T>{
    const response=await apiFetch(`${API_BASE}/admin/branches${path}`,{method,headers:this.getHeaders(token),credentials:'include',cache:'no-store',...(body===undefined?{}:{body:JSON.stringify(body)})});
    const data=await response.json();if(!response.ok)throw new SessionRefreshError(response.status,data.message||'Branch administration request failed');return data;
  }
  static async applicationSettings<T>(path:string,token:string,method='GET',body?:unknown):Promise<T>{
    const response=await apiFetch(`${API_BASE}/admin/settings${path}`,{method,headers:this.getHeaders(token),credentials:'include',cache:'no-store',...(body===undefined?{}:{body:JSON.stringify(body)})});
    const data=await response.json();if(!response.ok)throw new SessionRefreshError(response.status,data.message||'Settings request failed');return data;
  }

  static async getMyFamilies(token: string, signal?: AbortSignal): Promise<MyFamiliesDto> {
    const response = await apiFetch(`${API_BASE}/families/mine`, {
      headers: this.getHeaders(token),
      credentials: 'include',
      cache: 'no-store',
      signal,
    });
    const data = await response.json().catch(() => ({}));
    if (!response.ok) {
      throw new ApiError(response.status, data.errorCode, data.message || 'Could not load family membership');
    }
    return data as MyFamiliesDto;
  }

  static async exactLookup(type:string,id:string,token:string):Promise<{type:string;id:string;result:Record<string,unknown>}>{
    const response=await apiFetch(`${API_BASE}/admin/lookup?${new URLSearchParams({type,id})}`,{headers:this.getHeaders(token),credentials:'include',cache:'no-store'});
    const data=await response.json();if(!response.ok)throw new Error(data.message||'Lookup failed');return data;
  }

  static async culturalRuleProposals<T>(path:string,token:string,method='GET',body?:unknown):Promise<T>{
    const response=await apiFetch(`${API_BASE}/cultural/rule-proposals${path}`,{method,headers:this.getHeaders(token),credentials:'include',cache:'no-store',...(body===undefined?{}:{body:JSON.stringify(body)})});
    if(!response.ok)throw new Error('Cultural proposal action unconfirmed');
    return response.json();
  }

  static async cultural<T>(path:string,token:string,method='GET',body?:unknown):Promise<T>{
    const response=await apiFetch(`${API_BASE}/cultural/content${path}`,{method,headers:this.getHeaders(token),credentials:'include',cache:'no-store',...(body===undefined?{}:{body:JSON.stringify(body)})});
    const data=await response.json();if(!response.ok)throw new Error(data.message||'Cultural content request failed');return data;
  }

  static async rootsCoverage<T>(token:string):Promise<T>{
    const response=await apiFetch(`${API_BASE}/our-roots/coverage`,{headers:this.getHeaders(token),credentials:'include',cache:'no-store'});
    const data=await response.json();if(!response.ok)throw new Error(data.message||'The topics could not be loaded');return data;
  }

  /** A story picture. Null while the server is still preparing it. */
  static async culturalPicture(documentId:string,token:string):Promise<Blob|null>{
    const response=await apiFetch(`${API_BASE}/cultural/content/documents/${documentId}/picture`,{headers:this.getHeaders(token),credentials:'include',cache:'no-store'});
    if(response.status===503)return null;
    if(!response.ok)throw new Error('The picture could not be loaded');
    return response.blob();
  }

  static async profilePhoto(path:string,token:string,method='GET',body?:unknown):Promise<any> {
    const response=await apiFetch(`${API_BASE}/profile${path}`,{method,headers:this.getHeaders(token),credentials:'include',cache:'no-store',...(body===undefined?{}:{body:JSON.stringify(body)})});
    const data=await response.json();if(!response.ok)throw new Error(data.message||'Photo request failed');return data;
  }
  static async profileImage(assetId:string,token:string):Promise<Blob> {
    const response=await apiFetch(`${API_BASE}/profile/media/${assetId}?variant=thumbnail`,{headers:{Authorization:`Bearer ${token}`},credentials:'include',cache:'no-store'});
    if(!response.ok)throw new Error('Photo is not ready');return response.blob();
  }
  static async community<T = unknown>(path: string, token: string, method = 'GET', body?: unknown): Promise<T> {
    const response = await apiFetch(`${API_BASE}/community${path}`, {
      method, headers: this.getHeaders(token), credentials: 'include', cache: 'no-store',
      ...(body === undefined ? {} : { body: JSON.stringify(body) }),
    });
    const data = await response.json();
    if (!response.ok) throw new Error(data.message || `Community request failed (${response.status})`);
    return data as T;
  }

  static async communityImage(postId:string,assetId:string,token:string,variant='display'):Promise<Blob>{
    const response=await apiFetch(`${API_BASE}/community/posts/${postId}/media/${assetId}?variant=${variant}`,{headers:this.getHeaders(token),credentials:'include',cache:'no-store'});
    if(!response.ok)throw new Error(response.status===503?'Image is processing. Try again shortly.':'Image unavailable');
    return response.blob();
  }

  /** Null when this account may not open the event, or the photo is already gone. */
  static async eventPhoto(eventId: string, photoId: string, token: string, signal?: AbortSignal): Promise<Blob | null> {
    const response = await apiFetch(
      `${API_BASE}/calendar/events/${encodeURIComponent(eventId)}/photos/${encodeURIComponent(photoId)}`,
      { headers: this.getHeaders(token), credentials: 'include', cache: 'no-store', signal },
    );
    if (response.status === 403 || response.status === 404) return null;
    if (!response.ok) throw new Error('The photo could not be loaded');
    return response.blob();
  }

  private static getHeaders(token?: string): HeadersInit {
    const headers: Record<string, string> = { 'Content-Type': 'application/json' };
    if (token) {
      headers['Authorization'] = `Bearer ${token}`;
    }
    return headers;
  }

  static async requestOtp(dto: RequestOtpDto | { email: string }): Promise<RequestOtpResponse> {
    const res = await apiFetch(`${API_BASE}/auth/${'email' in dto ? 'email/request' : 'otp/request'}`, {
      method: 'POST',
      credentials: 'include',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(dto),
    });

    const data = await res.json();
    if (!res.ok) {
      throw new Error(data.message || data.messageNepali || 'OTP request failed');
    }
    return data;
  }

  static async verifyOtp(dto: VerifyOtpDto, email = false): Promise<AuthSessionDto> {
    const res = await apiFetch(`${API_BASE}/auth/${email ? 'email/verify' : 'otp/verify'}`, {
      method: 'POST',
      credentials: 'include',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(email ? { otpSessionId: dto.otpSessionId, code: dto.code } : dto),
    });

    const data = await res.json();
    if (!res.ok) {
      throw new Error(data.message || data.messageNepali || 'OTP verification failed');
    }
    return data;
  }

  static async passwordLogin(email: string, password: string): Promise<AuthSessionDto> {
    const res = await apiFetch(`${API_BASE}/auth/email/password/web-login`, {
      method: 'POST',
      credentials: 'include',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ email, password }),
    });
    const data = await res.json().catch(() => ({}));
    if (res.ok) return data;
    if (res.status === 429) throw new Error('Too many tries. Wait a few minutes, or sign in with a code.');
    if (res.status === 401) throw new Error('The email or password is not right. If you never set a password, sign in with a code.');
    throw new Error('Could not sign in just now. Please try again.');
  }

  static async refreshToken(dto?: RefreshTokenDto): Promise<AuthSessionDto> {
    const res = await apiFetch(`${API_BASE}/auth/refresh`, {
      method: 'POST',
      credentials: 'include',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(dto || {}),
    });

    const data = await res.json().catch(()=>({}));
    if (!res.ok) {
      throw new SessionRefreshError(res.status,data.message || data.messageNepali || 'Token refresh failed');
    }
    return data;
  }

  static async logout(dto?: LogoutDto, token?: string): Promise<void> {
    try {
      await apiFetch(`${API_BASE}/auth/logout`, {
        method: 'POST',
        credentials: 'include',
        headers: this.getHeaders(token),
        body: JSON.stringify(dto || {}),
      });
    } catch {
      // Best effort logout
    }
  }

  static async getMe(token: string): Promise<UserAccountDto> {
    const res = await apiFetch(`${API_BASE}/auth/me`, {
      credentials: 'include',
      headers: this.getHeaders(token),
    });

    const data = await res.json();
    if (!res.ok) {
      throw new Error(data.message || 'Failed to fetch user profile');
    }
    return data;
  }

  // --- Genealogy & Search ---
  static async searchPersons(query: PersonSearchQueryDto, token?: string): Promise<PersonSearchResponseDto> {
    const params = new URLSearchParams();
    if (query.query) params.append('query', query.query);
    if (query.branchId) params.append('branchId', query.branchId);
    if (query.generation) params.append('generation', String(query.generation));
    if (query.livingStatus) params.append('livingStatus', query.livingStatus);
    if (query.gender) params.append('gender', query.gender);
    if (query.moolGhar) params.append('moolGhar', query.moolGhar);
    if (query.includeArchived) params.append('includeArchived', 'true');
    if (query.page) params.append('page', String(query.page));
    if (query.limit) params.append('limit', String(query.limit));

    const res = await apiFetch(`${API_BASE}/genealogy/search?${params.toString()}`, {
      headers: this.getHeaders(token),
      credentials: 'include',
    });
    const data = await res.json();
    if (!res.ok) throw new Error(data.message || data.messageNepali || 'Search failed');
    return data;
  }

  static async getPerson(id: string, token?: string): Promise<PersonDetailDto> {
    const res = await apiFetch(`${API_BASE}/genealogy/people/${id}`, {
      headers: this.getHeaders(token),
      credentials: 'include',
    });
    const data = await res.json();
    if (!res.ok) throw new Error(data.message || data.messageNepali || 'Failed to fetch person');
    return data;
  }

  static async getTree(
    id: string,
    ancestorGenerations = 2,
    descendantGenerations = 2,
    token?: string,
  ): Promise<TreeNodeDto> {
    const res = await apiFetch(
      `${API_BASE}/genealogy/people/${id}/tree?ancestorGenerations=${ancestorGenerations}&descendantGenerations=${descendantGenerations}`,
      {
        headers: this.getHeaders(token),
        credentials: 'include',
      },
    );
    const data = await res.json();
    if (!res.ok) throw new Error(data.message || data.messageNepali || 'Failed to load family tree');
    return data;
  }

  static async listBranches(): Promise<Array<{ id: string; nameNepali: string; nameEnglish: string; code: string }>> {
    const token = await signedInToken();
    const res = await apiFetch(`${API_BASE}/genealogy/branches`, { headers: this.getHeaders(token) });
    const data = await res.json();
    if (!res.ok) throw new Error('Failed to load branches');
    return data;
  }

  static async createPerson(dto: AdminCreatePersonDto, token: string): Promise<PersonDetailDto> {
    const res = await apiFetch(`${API_BASE}/genealogy/people`, {
      method: 'POST',
      headers: this.getHeaders(token),
      credentials: 'include',
      body: JSON.stringify(dto),
    });
    const data = await res.json();
    if (!res.ok) throw new Error(data.message || data.messageNepali || 'Failed to create person');
    return data;
  }

  static async updatePerson(id: string, dto: AdminUpdatePersonDto, token: string): Promise<PersonDetailDto> {
    const res = await apiFetch(`${API_BASE}/genealogy/people/${id}`, {
      method: 'PATCH',
      headers: this.getHeaders(token),
      credentials: 'include',
      body: JSON.stringify(dto),
    });
    const data = await res.json();
    if (!res.ok) throw new ApiError(res.status, data.errorCode, data.message || data.messageNepali || 'Failed to update person');
    return data;
  }

  static async archivePerson(id: string, dto: AdminArchivePersonDto, token: string): Promise<void> {
    const res = await apiFetch(`${API_BASE}/genealogy/people/${id}/archive`, {
      method: 'POST',
      headers: this.getHeaders(token),
      credentials: 'include',
      body: JSON.stringify(dto),
    });
    const data = await res.json();
    if (!res.ok) throw new ApiError(res.status, data.errorCode, data.message || data.messageNepali || 'Failed to archive person');
  }

  static async restorePerson(id: string, dto: AdminArchivePersonDto, token: string): Promise<void> {
    const res = await apiFetch(`${API_BASE}/genealogy/people/${id}/restore`, {
      method: 'POST',
      headers: this.getHeaders(token),
      credentials: 'include',
      body: JSON.stringify(dto),
    });
    const data = await res.json();
    if (!res.ok) throw new ApiError(res.status, data.errorCode, data.message || data.messageNepali || 'Failed to bring back person');
  }

  static async addParentLink(
    childId: string,
    parentId: string,
    parentType: ParentType = ParentType.BIOLOGICAL,
    token: string,
  ): Promise<void> {
    const res = await apiFetch(`${API_BASE}/genealogy/people/${childId}/parents`, {
      method: 'POST',
      headers: this.getHeaders(token),
      credentials: 'include',
      body: JSON.stringify({ parentId, parentType }),
    });
    const data = await res.json();
    if (!res.ok) throw new ApiError(res.status, data.errorCode, data.message || data.messageNepali || 'Failed to add parent link');
  }

  /** Both steps or neither; sending it again is safe. */
  static async replaceParentLink(
    childId: string,
    body: { oldParentId: string; newParentId: string; parentType: ParentType; oldParentType?: ParentType },
    token: string,
  ): Promise<void> {
    await this.json(`/genealogy/people/${childId}/parents/replace`, token, 'POST', body);
  }

  static async removeParentLink(childId: string, parentId: string, token: string): Promise<void> {
    const res = await apiFetch(`${API_BASE}/genealogy/people/${childId}/parents/${parentId}`, {
      method: 'DELETE',
      headers: this.getHeaders(token),
      credentials: 'include',
    });
    const data = await res.json();
    if (!res.ok) throw new ApiError(res.status, data.errorCode, data.message || data.messageNepali || 'Failed to remove parent link');
  }

  static async addSpouseLink(
    personId: string,
    spouseId: string,
    status: SpouseStatus = SpouseStatus.CURRENT,
    marriageDateBs: string | undefined,
    token: string,
  ): Promise<void> {
    const res = await apiFetch(`${API_BASE}/genealogy/people/${personId}/spouses`, {
      method: 'POST',
      headers: this.getHeaders(token),
      credentials: 'include',
      body: JSON.stringify({ spouseId, status, marriageDateBs }),
    });
    const data = await res.json();
    if (!res.ok) throw new ApiError(res.status, data.errorCode, data.message || data.messageNepali || 'Failed to add spouse link');
  }

  static async removeSpouseLink(personId: string, spouseId: string, token: string): Promise<void> {
    const res = await apiFetch(`${API_BASE}/genealogy/people/${personId}/spouses/${spouseId}`, {
      method: 'DELETE',
      headers: this.getHeaders(token),
      credentials: 'include',
    });
    const data = await res.json();
    if (!res.ok) throw new ApiError(res.status, data.errorCode, data.message || data.messageNepali || 'Failed to remove spouse link');
  }

  // --- Duplicate Detection & Merge ---
  static async evaluateDuplicates(dto: EvaluatePersonDto, token: string): Promise<any[]> {
    const res = await apiFetch(`${API_BASE}/genealogy/duplicates/evaluate`, {
      method: 'POST',
      headers: this.getHeaders(token),
      credentials: 'include',
      body: JSON.stringify(dto),
    });
    const data = await res.json();
    if (!res.ok) throw new Error(data.message || data.messageNepali || 'Failed to evaluate duplicates');
    return data;
  }

  static async listDuplicateCandidates(
    query: DuplicateCandidateQueryDto,
    token: string,
  ): Promise<{ items: DuplicateCandidateDto[]; total: number }> {
    const params = new URLSearchParams();
    if (query.status) params.append('status', query.status);
    if (query.branchId) params.append('branchId', query.branchId);
    if (query.page) params.append('page', String(query.page));
    if (query.limit) params.append('limit', String(query.limit));

    const res = await apiFetch(`${API_BASE}/genealogy/duplicates/candidates?${params.toString()}`, {
      headers: this.getHeaders(token),
      credentials: 'include',
    });
    const data = await res.json();
    if (!res.ok) throw new Error(data.message || data.messageNepali || 'Failed to load duplicate queue');
    return data;
  }

  static async compareDuplicates(
    personAId: string,
    personBId: string,
    candidateId?: string,
    token?: string,
  ): Promise<DuplicateCompareDto> {
    const params = new URLSearchParams({ personAId, personBId });
    if (candidateId) params.append('candidateId', candidateId);

    const res = await apiFetch(`${API_BASE}/genealogy/duplicates/compare?${params.toString()}`, {
      headers: this.getHeaders(token),
      credentials: 'include',
    });
    const data = await res.json();
    if (!res.ok) throw new Error(data.message || data.messageNepali || 'Failed to load comparison');
    return data;
  }

  static async resolveCandidate(
    candidateId: string,
    dto: ResolveDuplicateCandidateDto,
    token: string,
  ): Promise<DuplicateCandidateDto> {
    const res = await apiFetch(`${API_BASE}/genealogy/duplicates/candidates/${candidateId}`, {
      method: 'PATCH',
      headers: this.getHeaders(token),
      credentials: 'include',
      body: JSON.stringify(dto),
    });
    const data = await res.json();
    if (!res.ok) throw new Error(data.message || data.messageNepali || 'Failed to resolve candidate');
    return data;
  }

  static async mergePersons(dto: MergePersonsDto, token: string): Promise<MergeResultDto> {
    const res = await apiFetch(`${API_BASE}/genealogy/duplicates/merge`, {
      method: 'POST',
      headers: this.getHeaders(token),
      credentials: 'include',
      body: JSON.stringify(dto),
    });
    const data = await res.json();
    if (!res.ok) throw new Error(data.message || data.messageNepali || 'Failed to execute merge');
    return data;
  }

  static async exportGenealogy(query: GenealogyExportQueryDto, token: string): Promise<GenealogyExportDto> {
    const params = new URLSearchParams();
    if (query.branchId) params.append('branchId', query.branchId);
    if (query.generationStart) params.append('generationStart', String(query.generationStart));
    if (query.generationEnd) params.append('generationEnd', String(query.generationEnd));
    if (query.format) params.append('format', query.format);

    const res = await apiFetch(`${API_BASE}/genealogy/export?${params.toString()}`, {
      headers: this.getHeaders(token),
      credentials: 'include',
    });
    const data = await res.json();
    if (!res.ok) throw new Error(data.message || data.messageNepali || 'Failed to export data');
    return data;
  }

  // --- Milestone 4: Claims Management ---
  static async listClaims(token: string, options?: { status?: string; branchId?: string }): Promise<ClaimDetailDto[]> {
    const params = new URLSearchParams();
    if (options?.status) params.append('status', options.status);
    if (options?.branchId) params.append('branchId', options.branchId);

    const res = await apiFetch(`${API_BASE}/claims?${params.toString()}`, {
      headers: this.getHeaders(token),
      credentials: 'include',
    });
    const data = await res.json();
    if (!res.ok) throw new Error(data.message || data.messageNepali || 'Failed to load claims');
    return data;
  }

  static async tier1Review(token: string, claimId: string, dto: { decision: 'VOUCHED' | 'REJECTED' | 'CORRECTION_REQUESTED' | 'CORRECTION_REQUIRED'; notes?: string }): Promise<any> {
    const res = await apiFetch(`${API_BASE}/claims/${claimId}/tier1-review`, {
      method: 'POST',
      headers: this.getHeaders(token),
      credentials: 'include',
      body: JSON.stringify(dto),
    });
    const data = await res.json();
    if (!res.ok) throw new ApiError(res.status, data.errorCode, data.message || data.messageNepali || 'Tier 1 review failed');
    return data;
  }

  static async tier2Review(token: string, claimId: string, dto: { decision: 'APPROVED' | 'REJECTED' | 'CORRECTION_REQUESTED' | 'CORRECTION_REQUIRED'; notes?: string }): Promise<any> {
    const res = await apiFetch(`${API_BASE}/claims/${claimId}/tier2-review`, {
      method: 'POST',
      headers: this.getHeaders(token),
      credentials: 'include',
      body: JSON.stringify(dto),
    });
    const data = await res.json();
    if (!res.ok) throw new ApiError(res.status, data.errorCode, data.message || data.messageNepali || 'Tier 2 approval failed');
    return data;
  }

  static async listClaimDisputes(token: string, claimId: string): Promise<ClaimDisputeDetailDto[]> {
    const res = await apiFetch(`${API_BASE}/claims/${encodeURIComponent(claimId)}/disputes`, {
      headers: this.getHeaders(token), credentials: 'include', cache: 'no-store',
    });
    if (!res.ok) throw new Error('Claim disputes unavailable');
    return res.json();
  }

  static async resolveDispute(token: string, disputeId: string, dto: ResolveClaimDisputeDto): Promise<ClaimDisputeDetailDto> {
    const res = await apiFetch(`${API_BASE}/claims/disputes/${disputeId}/resolve`, {
      method: 'POST',
      headers: this.getHeaders(token),
      credentials: 'include',
      body: JSON.stringify(dto),
    });
    const data = await res.json();
    if (!res.ok) throw new Error(data.message || data.messageNepali || 'Dispute resolution failed');
    return data;
  }

  // --- Milestone 4: Change Requests ---
  static async getChangeRequest(token: string, id: string, signal: AbortSignal): Promise<ChangeRequestDetailDto> {
    const response = await apiFetch(`${API_BASE}/change-requests/${encodeURIComponent(id)}`, {
      headers: this.getHeaders(token),
      credentials: 'include',
      cache: 'no-store',
      signal,
    });
    if (!response.ok) throw new Error('Relationship preview unavailable');
    return response.json();
  }

  static async listChangeRequests(token: string, options?: { status?: string; branchId?: string }): Promise<ChangeRequestDetailDto[]> {
    const params = new URLSearchParams();
    if (options?.status) params.append('status', options.status);
    if (options?.branchId) params.append('branchId', options.branchId);

    const res = await apiFetch(`${API_BASE}/change-requests?${params.toString()}`, {
      headers: this.getHeaders(token),
      credentials: 'include',
    });
    const data = await res.json();
    if (!res.ok) throw new Error(data.message || data.messageNepali || 'Failed to load change requests');
    return data;
  }

  static async reviewChangeRequest(token: string, id: string, dto: { status: 'APPROVED' | 'REJECTED'; reviewNotes?: string }): Promise<any> {
    const res = await apiFetch(`${API_BASE}/change-requests/${id}/review`, {
      method: 'POST',
      headers: this.getHeaders(token),
      credentials: 'include',
      body: JSON.stringify(dto),
    });
    const data = await res.json();
    if (!res.ok) throw new ApiError(res.status, data.errorCode, data.message || data.messageNepali || 'Change request review failed');
    return data;
  }

  static async approveFamilySending(token: string, dto: FamilyApprovalDto): Promise<FamilyApprovalResultDto> {
    const res = await apiFetch(`${API_BASE}/change-requests/family-sending/approve`, {
      method: 'POST',
      headers: this.getHeaders(token),
      credentials: 'include',
      body: JSON.stringify(dto),
    });
    const data = await res.json();
    if (!res.ok) throw new ApiError(res.status, data.errorCode, data.message || 'Approval failed');
    return data;
  }

  static async policyRequest(token:string,body?:unknown):Promise<any>{
    const res=await apiFetch(`${API_BASE}/me/policies${body===undefined?'':'/acknowledgements'}`,{method:body===undefined?'GET':'POST',headers:this.getHeaders(token),credentials:'include',cache:'no-store',...(body===undefined?{}:{body:JSON.stringify(body)})});
    if(!res.ok)throw new Error('Policy action unconfirmed');return res.json();
  }

  static async calendarRequest(token: string, path: string, method = 'GET', body?: unknown): Promise<any> {
    const res = await apiFetch(`${API_BASE}/calendar/${path}`, {method, headers: this.getHeaders(token), credentials:'include',
      cache:'no-store', ...(body === undefined ? {} : {body:JSON.stringify(body)})});
    const data = await res.json();
    if(!res.ok)throw new Error(data.message || 'Calendar action failed');
    return data;
  }

  // --- Milestone 4: Calendar Events ---
  static async rsvpCalendarEvent(token: string, id: string, response: 'GOING' | 'MAYBE' | 'DECLINED'): Promise<void> {
    const res = await apiFetch(`${API_BASE}/calendar/events/${encodeURIComponent(id)}/rsvp`, {
      method: 'POST', headers: this.getHeaders(token), credentials: 'include',
      body: JSON.stringify({ response }),
    });
    if (!res.ok) {
      const data = await res.json();
      throw new Error(data.message || 'RSVP could not be saved');
    }
  }

  static async changeRequestEvidence(token: string, requestId: string, signal: AbortSignal, assetId?: string) {
    const path = `/change-requests/${encodeURIComponent(requestId)}/evidence`;
    const response = await apiFetch(`${API_BASE}${path}${assetId ? `/${encodeURIComponent(assetId)}` : ''}`, {
      headers: { Authorization: `Bearer ${token}` },
      credentials: 'include',
      cache: 'no-store',
      signal,
    });
    if (!response.ok) throw new Error('Evidence is not accessible');
    return response;
  }

  static async downloadClaimEvidence(token: string, assetId: string): Promise<Blob> {
    // The current authenticated reviewer is authorized by the API. Do not reuse
    // claimant-bound signatures or navigate to a URL without the bearer token.
    const res = await apiFetch(`${API_BASE}/claims/evidence/${encodeURIComponent(assetId)}`, {
      headers: { Authorization: `Bearer ${token}` }, credentials: 'include', cache: 'no-store',
    });
    if (!res.ok) {
      const data = await res.json();
      throw new Error(data.message || 'Evidence is not accessible');
    }
    return res.blob();
  }

  static async listCalendarEvents(token: string, options?: { yearBs?: number; monthBs?: number }): Promise<CalendarEventDetailDto[]> {
    const params = new URLSearchParams();
    if (options?.yearBs) params.append('yearBs', String(options.yearBs));
    if (options?.monthBs) params.append('monthBs', String(options.monthBs));

    const res = await apiFetch(`${API_BASE}/calendar/events?${params.toString()}`, {
      headers: this.getHeaders(token),
      credentials: 'include',
    });
    const data = await res.json();
    if (!res.ok) throw new Error(data.message || data.messageNepali || 'Failed to load calendar events');
    return data;
  }

  static async createCalendarEvent(token: string, dto: any): Promise<CalendarEventDetailDto> {
    const res = await apiFetch(`${API_BASE}/calendar/events`, {
      method: 'POST',
      headers: this.getHeaders(token),
      credentials: 'include',
      body: JSON.stringify(dto),
    });
    const data = await res.json();
    if (!res.ok) throw new Error(data.message || data.messageNepali || 'Failed to create calendar event');
    return data;
  }

  // --- Milestone 4: Profile & Privacy ---
  static async updateProfile(token: string, dto: UpdateProfileDto): Promise<any> {
    const res = await apiFetch(`${API_BASE}/profile/profile`, {
      method: 'PATCH',
      headers: this.getHeaders(token),
      credentials: 'include',
      body: JSON.stringify(dto),
    });
    const data = await res.json();
    if (!res.ok) throw new Error(data.message || data.messageNepali || 'Failed to update profile');
    return data;
  }

  static async getProfile(token: string): Promise<any> {
    const res = await apiFetch(`${API_BASE}/profile/me`, {
      headers: this.getHeaders(token),
      credentials: 'include',
    });
    const data = await res.json();
    if (!res.ok) throw new Error(data.message || data.messageNepali || 'Failed to load profile');
    return data;
  }

  static async updatePrivacySettings(token: string, dto: PrivacySettingsDto): Promise<PrivacySettingsDto> {
    const res = await apiFetch(`${API_BASE}/profile/privacy`, {
      method: 'PUT',
      headers: this.getHeaders(token),
      credentials: 'include',
      body: JSON.stringify(dto),
    });
    const data = await res.json();
    if (!res.ok) throw new Error(data.message || data.messageNepali || 'Failed to update privacy settings');
    return data;
  }

  static async updateNotificationPreferences(token: string, dto: Partial<NotificationPreferencesDto>): Promise<NotificationPreferencesDto> {
    const res = await apiFetch(`${API_BASE}/profile/preferences`, {
      method: 'PUT',
      headers: this.getHeaders(token),
      credentials: 'include',
      body: JSON.stringify(dto),
    });
    const data = await res.json();
    if (!res.ok) throw new Error(data.message || data.messageNepali || 'Failed to update preferences');
    return data;
  }
}
