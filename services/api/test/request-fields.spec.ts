import { BadRequestException } from '@nestjs/common';
import { uuid } from '../src/common/validation/request-fields';

describe('uuid', () => {
  it.each([
    'a0000001-0000-0000-0000-000000000101', // seeded fictional family: valid in PostgreSQL, no RFC version bits
    '3f2b8c1e-5d4a-4c6b-9e7f-0a1b2c3d4e5f',
    '0193f2b8-c1e5-7d4a-8c6b-9e7f0a1b2c3d', // version 7
  ])('accepts %s, as the database does', id => {
    expect(uuid(id, 'person')).toBe(id);
  });

  it.each([
    'not-a-uuid', '', undefined, null, 5, {},
    'a0000001-0000-0000-0000-00000000010',
    'a0000001-0000-0000-0000-000000000101 ',
    'a0000001-0000-0000-0000-000000000101\n',
    "a0000001-0000-0000-0000-000000000101' OR 1=1",
    'g0000001-0000-0000-0000-000000000101',
  ])('rejects %p', value => {
    expect(() => uuid(value, 'person')).toThrow(new BadRequestException('Invalid person'));
  });
});
