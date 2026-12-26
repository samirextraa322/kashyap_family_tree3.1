import { ConflictException } from '@nestjs/common';
import { ChangeRequestType, Role } from '@kashyap/contracts';
import { CommunityService } from '../src/modules/community/community.service';
import { ElderAnswersService } from '../src/modules/chat/elder-answers.service';
import { ChangeRequestsService } from '../src/modules/change-requests/change-requests.service';
import { WaitingAdditionsService } from '../src/modules/change-requests/waiting-additions.service';
import type { AuthenticatedUser } from '../src/modules/auth/decorators/current-user.decorator';

const USER_ID = '11111111-1111-4111-8111-111111111111';
const PERSON_ID = '22222222-2222-4222-8222-222222222222';
const POST_ID = '33333333-3333-4333-8333-333333333333';
const COMMENT_ID = '44444444-4444-4444-8444-444444444444';
const CLIENT_ID = '55555555-5555-4555-8555-555555555555';
const REQUEST_ID = '66666666-6666-4666-8666-666666666666';
const FIRST_WAIT_ID = '77777777-7777-4777-8777-777777777777';
const MSG_ID = '88888888-8888-4888-8888-888888888888';
const Q_MSG_ID = '99999999-9999-4999-8999-999999999999';
const CONV_ID = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const Q_ID = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';

const member: AuthenticatedUser = {
  id: USER_ID,
  phoneNumber: '+9779800000000',
  personId: PERSON_ID,
  roles: [Role.VERIFIED_MEMBER],
  roleAssignments: [],
  branchIds: [],
  sessionId: 'sess-1',
};

const FAMILY = { families: ['00000000-0000-4000-8000-000000000001'], own: null, of_branch: null };

function makeDb(answers: (sql: string, params?: unknown[]) => { rows: unknown[] } | Promise<{ rows: unknown[] }>) {
  // Which family the writer writes for (familyForWrite).
  const handler: typeof answers = (sql, params) => (sql.includes('AS of_branch') ? { rows: [FAMILY] } : answers(sql, params));
  const client = {
    query: jest.fn(async (sql: string, params?: unknown[]) => handler(sql, params)),
  };
  return {
    client,
    query: jest.fn(async (sql: string, params?: unknown[]) => handler(sql, params)),
    transaction: jest.fn(async <T>(fn: (c: typeof client) => Promise<T>) => fn(client)),
  };
}

describe('WEAK-SIGNAL idempotency', () => {
  describe('CommunityService.createPost', () => {
    const existingPost = {
      id: POST_ID,
      author_user_id: USER_ID,
      branch_id: null,
      title: 'Fictional title',
      content: 'Fictional content',
      category: 'DISCUSSION',
      status: 'PENDING',
      version: 1,
      created_at: new Date('2026-12-25T00:00:00Z'),
      updated_at: new Date('2026-12-25T00:00:00Z'),
    };

    it('replays an existing post when clientPostId already exists', async () => {
      const db = makeDb((sql) => {
        if (sql.includes('WHERE author_user_id=$1 AND client_post_id=$2')) {
          return { rows: [existingPost] };
        }
        if (sql.includes('INSERT INTO community_posts')) {
          throw new Error('Must not insert duplicate post');
        }
        return { rows: [] };
      });
      const audit = { recordAuditIntent: jest.fn() };
      const svc = new CommunityService(db as never, audit as never);

      const res = await svc.createPost(member, {
        title: 'Fictional title',
        content: 'Fictional content',
        category: 'DISCUSSION',
        clientPostId: CLIENT_ID,
      });

      expect(res.id).toBe(POST_ID);
      expect((res as { alreadyCreated?: boolean }).alreadyCreated).toBe(true);
      expect(audit.recordAuditIntent).not.toHaveBeenCalled();
    });

    it('recovers from concurrent unique violation (23505) on clientPostId', async () => {
      let lookupCalls = 0;
      const db = makeDb((sql) => {
        if (sql.includes('WHERE author_user_id=$1 AND client_post_id=$2')) {
          lookupCalls++;
          return { rows: lookupCalls === 1 ? [] : [existingPost] };
        }
        if (sql.includes('INSERT INTO community_posts')) {
          const err = new Error('duplicate key') as Error & { code: string };
          err.code = '23505';
          throw err;
        }
        return { rows: [] };
      });
      const audit = { recordAuditIntent: jest.fn() };
      const svc = new CommunityService(db as never, audit as never);

      const res = await svc.createPost(member, {
        title: 'Fictional title',
        content: 'Fictional content',
        category: 'DISCUSSION',
        clientPostId: CLIENT_ID,
      });

      expect(res.id).toBe(POST_ID);
      expect((res as { alreadyCreated?: boolean }).alreadyCreated).toBe(true);
    });

    it('throws ConflictException instead of 500 if duplicate clientPostId refers to a deleted post', async () => {
      const db = makeDb((sql) => {
        if (sql.includes('WHERE author_user_id=$1 AND client_post_id=$2')) {
          return { rows: [] };
        }
        if (sql.includes('INSERT INTO community_posts')) {
          const err = new Error('duplicate key') as Error & { code: string };
          err.code = '23505';
          throw err;
        }
        return { rows: [] };
      });
      const svc = new CommunityService(db as never, { recordAuditIntent: jest.fn() } as never);

      await expect(
        svc.createPost(member, {
          title: 'Fictional title',
          content: 'Fictional content',
          category: 'DISCUSSION',
          clientPostId: CLIENT_ID,
        }),
      ).rejects.toBeInstanceOf(ConflictException);
    });
  });

  describe('CommunityService.addComment', () => {
    const publishedPost = {
      id: POST_ID,
      author_user_id: USER_ID,
      branch_id: null,
      status: 'PUBLISHED',
      comments_enabled: true,
    };

    it('replays an existing comment when clientCommentId already exists', async () => {
      const db = makeDb((sql) => {
        if (sql.includes('FROM community_posts p WHERE p.id = $1')) return { rows: [publishedPost] };
        if (sql.includes('WHERE post_id=$1 AND author_user_id=$2 AND client_comment_id=$3')) {
          return { rows: [{ id: COMMENT_ID, content: 'Namaste' }] };
        }
        if (sql.includes('INSERT INTO community_comments')) {
          throw new Error('Must not insert duplicate comment');
        }
        return { rows: [] };
      });
      const audit = { recordAuditIntent: jest.fn() };
      const svc = new CommunityService(db as never, audit as never);

      const res = await svc.addComment(POST_ID, member, {
        content: 'Namaste',
        clientCommentId: CLIENT_ID,
      });

      expect(res.id).toBe(COMMENT_ID);
      expect((res as { alreadyCreated?: boolean }).alreadyCreated).toBe(true);
      expect(audit.recordAuditIntent).not.toHaveBeenCalled();
    });
  });

  describe('ElderAnswersService.decide', () => {
    const answerRow = {
      id: MSG_ID,
      conversation_id: CONV_ID,
      sender_id: USER_ID,
      reply_to_message_id: Q_MSG_ID,
      deleted_at: null,
    };
    const questionRow = {
      id: Q_MSG_ID,
      conversation_id: CONV_ID,
      sender_id: 'cccccccc-cccc-4ccc-8ccc-cccccccccccc',
      question_id: Q_ID,
      deleted_at: null,
    };

    function makeElderService(existingAudience: string) {
      const db = makeDb((sql) => {
        if (sql.includes('FROM user_accounts WHERE id = $1')) {
          return { rows: [{ person_id: PERSON_ID, is_active: true, is_suspended: false, deleted_at: null }] };
        }
        if (sql.includes('FROM user_roles WHERE user_id = $1')) {
          return { rows: [{ role: Role.VERIFIED_MEMBER }] };
        }
        if (sql.includes('FROM chat_messages WHERE id = $1 FOR UPDATE')) return { rows: [answerRow] };
        if (sql.includes('FROM chat_messages WHERE id = $1 FOR SHARE')) return { rows: [questionRow] };
        if (sql.includes('FROM elder_question_answers WHERE answer_message_id = $1')) {
          return {
            rows: [
              {
                id: REQUEST_ID,
                audience: existingAudience,
                kept_at: new Date('2026-12-25T02:00:00Z'),
              },
            ],
          };
        }
        return { rows: [] };
      });
      const chat = { access: jest.fn(async () => ({ conversation_type: 'DIRECT' })) };
      return new ElderAnswersService(
        db as never,
        { recordAuditIntent: jest.fn() } as never,
        chat as never,
        {} as never,
        {} as never,
      );
    }

    it('returns existing decision idempotently when retried with the same audience', async () => {
      const svc = makeElderService('IMMEDIATE_FAMILY');
      const res = await svc.decide(MSG_ID, member, { audience: 'IMMEDIATE_FAMILY' });
      expect(res).toMatchObject({
        id: REQUEST_ID,
        audience: 'IMMEDIATE_FAMILY',
        alreadyDecided: true,
      });
    });

    it('still rejects with 409 Conflict when retried with a different audience', async () => {
      const svc = makeElderService('IMMEDIATE_FAMILY');
      await expect(
        svc.decide(MSG_ID, member, { audience: 'RELATIVES' }),
      ).rejects.toBeInstanceOf(ConflictException);
    });
  });

  describe('ChangeRequestsService.submitRequest & WaitingAdditionsService.addOnto', () => {
    const existingReq = {
      id: REQUEST_ID,
      target_person_id: PERSON_ID,
      requester_user_id: USER_ID,
      request_type: ChangeRequestType.EDIT_PERSON,
      status: 'PENDING',
      base_version: 1,
      version: 1,
      proposed_changes: { occupation: 'Teacher' },
      reason: 'Update occupation',
      resubmission_count: 0,
      created_at: '2026-12-25T00:00:00.000Z',
      updated_at: '2026-12-25T00:00:00.000Z',
    };

    it('replays an existing change request on matching clientRequestId', async () => {
      const db = makeDb((sql) => {
        if (sql.includes('WHERE requester_user_id = $1 AND client_request_id = $2')) {
          return { rows: [existingReq] };
        }
        if (sql.includes('INSERT INTO genealogy_change_requests')) {
          throw new Error('Must not insert duplicate change request');
        }
        return { rows: [] };
      });
      const svc = new ChangeRequestsService(
        db as never,
        { findById: jest.fn(async () => ({ branch_id: null })) } as never,
        {} as never,
        {} as never,
        { recordAuditIntent: jest.fn() } as never,
        { computeVisualDiff: jest.fn(() => undefined) } as never,
        {} as never,
        { canSeePerson: jest.fn(async () => true) } as never,
        {} as never,
        {} as never,
      );

      const res = await svc.submitRequest(USER_ID, {
        targetPersonId: PERSON_ID,
        type: ChangeRequestType.EDIT_PERSON,
        proposedChanges: { occupation: 'Teacher' },
        reason: 'Update occupation',
        clientRequestId: CLIENT_ID,
      });

      expect(res.id).toBe(REQUEST_ID);
    });

    it('replays an existing waiting addition on matching clientRequestId', async () => {
      const existingWaiting = {
        ...existingReq,
        request_type: ChangeRequestType.ADD_CHILD,
        status: 'ON_HOLD',
        target_person_id: null,
        waits_for_id: FIRST_WAIT_ID,
        proposed_changes: {
          primaryNameNepali: 'राम',
          gender: 'MALE',
          livingStatus: 'LIVING',
        },
      };
      const db = makeDb((sql) => {
        if (sql.includes('WHERE requester_user_id = $1 AND client_request_id = $2')) {
          return { rows: [existingWaiting] };
        }
        if (sql.includes('INSERT INTO genealogy_change_requests')) {
          throw new Error('Must not insert duplicate waiting addition');
        }
        return { rows: [] };
      });
      const svc = new WaitingAdditionsService(
        db as never,
        { recordAuditIntent: jest.fn() } as never,
        {} as never,
        { assertUnderLimit: jest.fn(), assertNotWaiting: jest.fn() } as never,
      );

      const res = await svc.addOnto(USER_ID, {
        waitsForRequestId: FIRST_WAIT_ID,
        type: ChangeRequestType.ADD_CHILD,
        proposedChanges: {
          primaryNameNepali: 'राम',
          gender: 'MALE',
          livingStatus: 'LIVING',
        },
        reason: 'Adding child',
        clientRequestId: CLIENT_ID,
      });

      expect(res.id).toBe(REQUEST_ID);
    });
  });
});
