import { ForbiddenException } from '@nestjs/common';
import { AccountRateLimitException } from '../src/redis/account-rate-limiter.service';
import { FamilyCodeJoinController } from '../src/modules/family-code-join/family-code-join.controller';
import { DistantJoinController } from '../src/modules/distant-join/distant-join.controller';
import { FamilyCodeJoinService } from '../src/modules/family-code-join/family-code-join.service';
import { DistantJoinService } from '../src/modules/distant-join/distant-join.service';

const id = '11111111-1111-4111-8111-111111111111';
const clientId = '22222222-2222-4222-8222-222222222222';
const user = { id } as never;
const quota = new AccountRateLimitException('chatMessages', 1);

describe('SAFE-62 limited chat authorization and lost replies', () => {
  it.each(['sendChat', 'adminSendChat'] as const)('%s checks request authority even at quota', async method => {
    const service = { [method]: jest.fn().mockRejectedValue(new ForbiddenException()) };
    const controller = new FamilyCodeJoinController(service as never, { consume: jest.fn().mockRejectedValue(quota) } as never);
    await expect(controller[method](user, id, { text: 'Hello' })).rejects.toBeInstanceOf(ForbiddenException);
    expect(service[method]).toHaveBeenCalledWith(user, id, { text: 'Hello' }, quota);
  });

  it.each(['sendUnplacedMyChat', 'adminSendChat'] as const)('%s checks unplaced authority even at quota', async method => {
    const service = { sendUnplacedChat: jest.fn().mockRejectedValue(new ForbiddenException()) };
    const controller = new DistantJoinController(service as never, { consume: jest.fn().mockRejectedValue(quota) } as never);
    const result = method === 'adminSendChat' ? controller.adminSendChat(user, id, { text: 'Hello' }) : controller.sendUnplacedMyChat(user, { text: 'Hello' });
    await expect(result).rejects.toBeInstanceOf(ForbiddenException);
    expect(service.sendUnplacedChat).toHaveBeenCalled();
  });

  it.each([false, true])('family waiting chat checks only own scoped replay at quota (stored=%s)', async stored => {
    const prior = { id: clientId, sender_id: id, message_text: 'Hello', created_at: new Date(0) };
    const query = jest.fn(async (sql: string) => {
      if (sql.includes('FROM chat_conversations')) return { rows: [{ id }] };
      if (sql.includes('FROM chat_messages')) return { rows: stored ? [prior] : [] };
      return { rows: [prior] };
    });
    const db = { transaction: async (work: (tx: unknown) => Promise<unknown>) => work({ query }) };
    const service = new FamilyCodeJoinService(db as never, {} as never, {} as never, {} as never, {} as never, {} as never, {} as never);
    const internals = service as unknown as {
      requireActiveWaitingRequest: () => Promise<unknown>;
      resolveAdminCounterpart: () => Promise<string>;
      blockState: () => Promise<unknown>;
      emitSimpleNotice: () => Promise<void>;
      sendChat: (actor: unknown, request: string, body: unknown, denial?: Error) => Promise<unknown>;
    };
    jest.spyOn(internals, 'requireActiveWaitingRequest').mockResolvedValue({ id });
    jest.spyOn(internals, 'resolveAdminCounterpart').mockResolvedValue(clientId);
    jest.spyOn(internals, 'blockState').mockResolvedValue({ blocked: false });
    jest.spyOn(internals, 'emitSimpleNotice').mockResolvedValue();
    const result = internals.sendChat(user, id, { text: 'Hello', clientMessageId: clientId }, quota);
    if (stored) await expect(result).resolves.toMatchObject({ id: clientId, text: 'Hello' });
    else await expect(result).rejects.toBe(quota);
    expect(query).toHaveBeenCalledWith(expect.stringContaining('sender_id=$2 AND client_message_id=$3'), [id, id, clientId]);
    expect(query.mock.calls.some(([sql]) => sql.includes('INSERT INTO chat_messages'))).toBe(false);
  });

  it.each([false, true])('unplaced chat checks only own scoped replay at quota (stored=%s)', async stored => {
    const prior = { id: clientId, sender_id: id, message_text: 'Hello', created_at: new Date(0) };
    const query = jest.fn(async (sql: string) => ({ rows: sql.includes('FROM chat_messages') && !stored ? [] : [prior] }));
    const db = { transaction: async (work: (tx: unknown) => Promise<unknown>) => work({ query }) };
    const service = new DistantJoinService(db as never, {} as never, {} as never, {} as never, {} as never, {} as never, {} as never);
    const internals = service as unknown as {
      resolveUnplacedChat: () => Promise<unknown>;
      sendUnplacedChat: (actor: unknown, body: unknown, request?: string, denial?: Error) => Promise<unknown>;
    };
    jest.spyOn(internals, 'resolveUnplacedChat').mockResolvedValue({ conversationId: id });
    const result = internals.sendUnplacedChat(user, { text: 'Hello', clientMessageId: clientId }, undefined, quota);
    if (stored) await expect(result).resolves.toMatchObject({ id: clientId, text: 'Hello' });
    else await expect(result).rejects.toBe(quota);
    expect(query).toHaveBeenCalledWith(expect.stringContaining('sender_id=$2 AND client_message_id=$3'), [id, id, clientId]);
    expect(query.mock.calls.some(([sql]) => sql.includes('INSERT INTO chat_messages'))).toBe(false);
  });
});
