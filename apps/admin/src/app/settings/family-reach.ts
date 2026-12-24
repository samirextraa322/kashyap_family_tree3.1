import type { ApplicationSettingDto } from '@kashyap/contracts';

/** Plain words for the two settings that say how far members see in the family. */
const RELATIVES = 'visibility.relatives_generations';
const FAMILY_LINE = 'visibility.family_line_generations';

const COUSINS = ['', '', 'cousins', 'second cousins', 'third cousins', 'fourth cousins'];

export function isFamilyReach(setting: ApplicationSettingDto): boolean {
  return setting.key === RELATIVES || setting.key === FAMILY_LINE;
}

const generations = (n: number) => `${n} ${n === 1 ? 'generation' : 'generations'} back`;

export function reachLabel(setting: ApplicationSettingDto, value: unknown): string {
  if (value === null || value === undefined) return 'Not set before';
  const n = Number(value);
  return n === setting.noLimitValue ? 'No limit' : generations(n);
}

/** Who a member sees with this value, by example. */
export function reachExample(setting: ApplicationSettingDto, value: number): string {
  if (setting.key === RELATIVES) {
    if (value === 1) return 'Members see their brothers and sisters, nephews and nieces. Uncles, aunts and cousins are not shown.';
    if (value === 2) return 'Members also see their uncles, aunts and cousins, and the children of cousins.';
    return `Members also see their ${COUSINS[value]}: people who share an ancestor ${generations(value)}.`;
  }
  const people = value === setting.noLimitValue
    ? 'Everyone who shares an ancestor with the member, however far back'
    : `Everyone who shares an ancestor up to ${generations(value)}${COUSINS[value] ? `, such as ${COUSINS[value]}` : ''}`;
  return `${people}. Only their name and generation, and only people who have died or who chose to be shown.`;
}

/** Every value that can be chosen now. The family line never reaches less far than relatives. */
export function reachValues(setting: ApplicationSettingDto, all: ApplicationSettingDto[]): number[] {
  const other = all.find((s) => s.key === (setting.key === RELATIVES ? FAMILY_LINE : RELATIVES));
  const limit = other ? Number(other.value) : undefined;
  const values: number[] = [];
  for (let n = setting.minimum ?? 1; n <= (setting.maximum ?? 1); n++) {
    if (setting.key === RELATIVES && limit !== undefined && limit !== other?.noLimitValue && n > limit) continue;
    if (setting.key === FAMILY_LINE && limit !== undefined && n < limit) continue;
    values.push(n);
  }
  if (setting.noLimitValue !== undefined) values.push(setting.noLimitValue);
  return values;
}

/** The one sentence an administrator must read before saving; null when nothing changes. */
export function reachChange(setting: ApplicationSettingDto, next: number): string | null {
  const far = (n: number) => (n === setting.noLimitValue ? Infinity : n);
  const now = far(Number(setting.value));
  if (far(next) === now) return null;
  return far(next) > now ? 'This lets members see more people.' : 'This lets members see fewer people.';
}
