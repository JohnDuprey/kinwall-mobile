/** Older servers omit kind. Pets are subjects, never human actors. */
export const humanMembers = <T extends { kind?: string }>(members: T[]): T[] => members.filter(member => member.kind !== 'pet')

