/**
 * Members see each other through verified family links. Fixtures whose people only need to know each
 * other are made brothers and sisters: one shared parent without a name or an account.
 */
interface Queryable { query(sql: string, params?: unknown[]): Promise<{ rows: Array<Record<string, unknown>> }> }

export async function makeSiblings(db: Queryable, personIds: Array<string | null | undefined>): Promise<string> {
  const parent = (await db.query("INSERT INTO persons(gender,living_status,generation) VALUES('UNKNOWN','DECEASED',1) RETURNING id")).rows[0].id as string;
  for (const child of personIds) {
    if (child) await db.query("INSERT INTO parent_links(parent_id,child_id,confidence) VALUES($1,$2,'VERIFIED')", [parent, child]);
  }
  return parent;
}
