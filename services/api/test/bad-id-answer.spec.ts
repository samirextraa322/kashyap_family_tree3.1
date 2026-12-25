import { BadRequestException, NotFoundException } from '@nestjs/common';
import { withoutBadId } from '../src/modules/analytics/analytics-exception.filter';

const pgError = (message: string, code = '22P02') => Object.assign(new Error(message), { code });

describe('an id that is no id', () => {
  const bad = pgError('invalid input syntax for type uuid: "xyz"');

  it('in the address is answered as not found', () => {
    expect(withoutBadId(bad, '/claims/xyz?full=1')).toBeInstanceOf(NotFoundException);
    expect(withoutBadId(pgError('invalid input syntax for type uuid: "a b"'), '/claims/a%20b')).toBeInstanceOf(NotFoundException);
  });

  it('elsewhere in the request is a bad request, without repeating the value', () => {
    const answer = withoutBadId(bad, '/claims?person=xyz') as BadRequestException;
    expect(answer).toBeInstanceOf(BadRequestException);
    expect(answer.message).not.toContain('xyz');
    expect(withoutBadId(bad, '/claims/%E0%A4%A')).toBeInstanceOf(BadRequestException);
  });

  it('leaves every other error as it is', () => {
    for (const error of [pgError('invalid input syntax for type integer: "xyz"'), pgError('duplicate key', '23505'), new Error('x'), null]) {
      expect(withoutBadId(error, '/claims/xyz')).toBe(error);
    }
  });
});
