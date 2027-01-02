# STAT-121 — SQL plan resilience without statistics

Read-only source review, 2 January 2027. Builder rules read first. No database, EXPLAIN, queue script, tests, installs, production changes, git commit or branch/worktree changes. Only this report was written; the checkout already contains unrelated changes. Reviewed the working-tree SQL, including the existing repair in `tree-reader.ts`.

These are ranked **static risks**, not measured slow queries. “Size” below means a useful stress-test size, not a measured failure threshold: latency depends on graph shape, total database size, cache and PostgreSQL settings. Missing statistics can affect the whole database even when the selected family is small. An index's existence does not prove that the planner will choose it. `LATERAL` alone is not a fence; `OFFSET 0` prevents flattening but does not force an index scan. Preserve every existing family, confidence, status, archive and visibility predicate in a repair. Do not enable gated features to make these paths reachable.

Index shorthand: **edges** = `parent_links UNIQUE(parent_id,child_id)` and `spouse_links UNIQUE(person_id,spouse_id)` in migration 001, plus reverse endpoint indexes in 004. **names** = `person_names(person_id)` in 054, normalized-name GIN in 042, name/phonetic-key GIN in 084, raw full-name GIN in 001. Foreign keys alone do not create indexes.

## Ranked findings (10)

### 1. Viewer and reverse visibility circles: recursive joins to whole edge relations

- **Location:** `services/api/src/modules/genealogy/privacy/family-circles.service.ts:37` (`viewerLinksSql`, especially 40–48), `:66` (`aroundPersonSql`, 72–75), `:160` (`severalCircleDataSql`).
- **Asked:** viewer circles on member requests through `withCircles`/`forPerson`; reverse circles for notices through `viewersOf`; several-place projection can repeat the work per membership. Request reuse avoids some repeats, not the first expensive walk.
- **Size/risk:** stress at 10,000 people/roughly tens of thousands of edges, with a wide descendant line. Recursive worktable joins to `links`/`steps` can repeatedly scan the underlying links and persons with poor estimates. The bounded variant materializes edge CTEs: these intermediate relations have no endpoint indexes. Its 20,000-person limit does not bound every upstream recursive operation.
- **Index:** edges and persons PK exist; they do not index a materialized CTE.
- **Smallest repair:** for each recursive state, use separate fenced parameterized endpoint lookups on base parent/spouse tables, with endpoint persons checked by PK. Preserve `UNION` versus `UNION ALL`, depth and room state, and the current blood limit. For intentionally shared materialized edges, use the existing map approach of `severalCircleSetsSql` rather than repeatedly joining an unindexed CTE.
- **Confidence:** high structural risk; exact plan and benefit unverified.

### 2. Shared private-branch membership walk; distant-join multiplies its cost

- **Location:** `services/api/src/database/repositories/branch-wall.ts:34` (`branchMembershipCtes`, recursive join at 43 and spouse expansion at 52). Concrete distant-join callers: `services/api/src/modules/distant-join/distant-join.service.ts:2326`, `:2339`, `:2347`.
- **Asked:** branch visibility for member lists/trees/feeds and join flows. The distant-join candidate loop calls `branchHidden` separately for candidate accounts; fallback selection asks membership again. No fixed invocation count: it grows with candidates.
- **Size/risk:** 10,000-person branched families, overlapping roots, or tens/hundreds of reviewer candidates. Plain recursive parent joins and repeatedly referenced `bdown`/`bmarried` intermediates depend on join estimates; repeated complete branch calculations multiply the damage.
- **Index:** edges; branch root and membership indexes exist. Recursive/materialized intermediate results have none.
- **Smallest repair:** fence the base parent lookup by `d.person_id` and split spouse directions into indexed probes; preserve `sure`, `private`, branch-root stopping and spouse exclusion rules. Reuse the existing batch reader machinery for candidate visibility instead of one full walk per candidate, with identical account-specific block decisions.
- **Confidence:** high for repeated work and exposure; medium for which internal join loses first.

### 3. Kinship distance walk expands a four-arm edge relation

- **Location:** `services/api/src/modules/genealogy/privacy/kinship-read.ts:22` and `:45–57`.
- **Asked:** each `distancesFrom`; `distance` computes the same full bounded walk even for one target. Search's inviter scope calls it (`search.service.ts:119`); other kinship consumers share the port.
- **Size/risk:** 10,000 people with many reachable people at successive depths. The edge-union/worktable/person joins can choose repeated scans. `(id,depth)` deduplication allows a person at several depths. Grouping and ordering precede the 5,000-row limit, so that limit is not a work limit.
- **Index:** edges and persons PK.
- **Smallest repair:** replace recursive `JOIN edges` with four fenced endpoint probes and a fenced persons PK lookup, keeping the exact edge predicates and `(id,depth)` state. Do not change to visited-person-only recursion without separately proving distance semantics.
- **Confidence:** high structural match; unmeasured.

### 4. Event-day reminders enumerate accounts using an OR/EXISTS join

- **Location:** `services/api/src/modules/calendar/calendar-delivery.service.ts:214`; analogous backfill in `database/migrations/072_calendar_event_day_delivery.sql:23`.
- **Asked:** event-day reminder synchronization for an event (including recipient-specific calls); migration 072 once on installation/upgrade. Runtime path is the primary concern.
- **Size/risk:** 10,000 accounts with a sparsely invited event; migration/backfill across thousands of events. Host equality OR correlated invitation existence makes account enumeration attractive even for one event. The inner invitation predicate adds user/person alternatives.
- **Index:** accounts PK, event PK; active invitation endpoint/event indexes in 177, live person uniqueness in 075. They help probes but do not remove enumeration of all accounts.
- **Smallest repair:** form candidate account IDs as host UNION direct invited accounts UNION accounts resolved from invited persons using the exact current `accountPersonSql` mapping; then PK-look up accounts and apply unchanged `eventVisibility` and time filters. Deduplicate IDs before INSERT so a host who is also invited remains one row. Apply future migration changes in a new migration, never edit 072.
- **Confidence:** high.

### 5. Duplicate finder combines indexed similarity with an unindexed substring join

- **Location:** `services/api/src/database/repositories/duplicate.repository.ts:321–332`.
- **Asked:** duplicate suggestions during person entry/checks; repeated checks during bulk workflows amplify cost.
- **Size/risk:** 10,000 people and multiple aliases/input names; 100,000 names is a useful larger fixture. Names × input `unnest` tests OR across name key, phonetic key, raw fallback and `strpos`. `strpos(n.name_key,q.nk)>0` has no matching index predicate. Grouping and maximum-score ordering consume candidates before LIMIT 50.
- **Index:** names GINs and person lookup exist; none directly serves `strpos`.
- **Smallest repair:** split candidate arms and deduplicate person IDs before retaining the original MAX score, order and limit. Keep a separately family-scoped exact `strpos` arm (ordinary trigram `%` cannot replace substring membership). An indexed LIKE prefilter may help that arm, but must escape wildcard characters, preserve empty/null semantics and retain `strpos` as the final check. Probe candidate persons by fenced PK lookup so a poor join plan cannot reread persons per name. Some linear substring work remains; an OFFSET fence alone cannot fix it.
- **Confidence:** high for unavoidable scan arm; medium for cold-plan amplification.

### 6. Descendant event audiences recurse through ordinary link/person joins

- **Location:** `services/api/src/modules/calendar/calendar-audience.service.ts:168–172`; preset variant `calendar-audience-presets.ts:283–310`.
- **Asked:** member audience previews/resolution and audience re-resolution work after graph changes.
- **Size/risk:** a root with thousands of descendants in a 10,000-person family. A small policy result limit does not guarantee a small recursive input; the preset's DISTINCT/ORDER BY requires upstream work. Repeated whole-link/person reads can occur per recursive iteration.
- **Index:** edges and persons PK.
- **Smallest repair:** fenced parent endpoint lookup per walk row, then fenced person PK lookup, leaving all visibility predicates in the same stage. Preserve plain `(id)` UNION in the first variant and `(id,depth)`/depth bound in the preset. Do not move LIMIT into recursion: that changes selected rows and oversized-selection refusal.
- **Confidence:** high structural risk.

### 7. Archive cascade trigger rescans event audiences per changed edge

- **Location:** `database/migrations/085_edge_archive_cascade.sql:50`, query at `:74`, row triggers at `:114–148`.
- **Asked:** every qualifying edge update/delete and person archive, inside the writer's transaction; imports or bulk graph edits can invoke it many times.
- **Size/risk:** thousands of active events/previews × thousands of modified edges. It joins events to previews and tests JSON node containment for each invocation; the complex event OR includes recurrence subqueries. Poor estimates can repeat scans of previews/events. This has an inherent repeated-scan problem even with good statistics.
- **Index:** event/preview PKs and recurrence lookup indexes exist; no index on `cap.basis->'nodes'` was found. The preview actor/expiry index in 043 does not serve node containment.
- **Smallest repair:** in a new migration, provide an expression GIN index for `(basis->'nodes')` and start with the same node-containment candidates in a fenced subquery, then probe/lock matching event rows by PK in original order; retain every lifecycle/time/recurrence condition and per-row graph-version behavior. This reduces candidate work without changing transaction semantics. Statement-level batching is a larger follow-up, not assumed equivalent here.
- **Confidence:** high repeated work; medium that the proposed access-path change is sufficient.

### 8. Family-code names tree does a sorted name subquery for every person

- **Location:** `services/api/src/modules/family-code-join/family-code-join-tree.ts:90–106`; `countVisibleFamilyPeople` at the end calls the whole tree builder.
- **Asked:** Stage 0/1 names tree and visible-person count; a count pays for names, links, waiting nodes and branch work too.
- **Size/risk:** 10,000 people and several names each. With 054 present this is thousands of small indexed lookups, not necessarily the original catastrophe. Still, correlated sorted LIMIT is repeated for every family person, including people later hidden in application code; count-only calls pay it unnecessarily.
- **Index:** names(person_id) exists; no index matching the full primary/language/id ordering was found.
- **Smallest repair:** for the tree, add an ordering index on `(person_id,is_primary DESC,(CASE WHEN language='en' THEN 0 ELSE 1 END),id)` in a new migration. Preserve `NULLIF(BTRIM(...),'')` after selecting the same first row. For counts, reuse exactly the existing branch/minor predicates without building names/edges; do not substitute a raw family count.
- **Confidence:** medium; lower priority because the crucial person_id index already exists.

### 9. Connected-family visibility starts from a global connection relation

- **Location:** `services/api/src/database/repositories/family-door.ts:68–113` (`connectedSql`; standing marriages at 58, blocks at 53).
- **Asked:** connected person cards/tree/search/photo and embedded content visibility when the connection flag permits it. Embedding `connectedPeopleSql(account)` under another row can multiply evaluation.
- **Size/risk:** thousands of connections across families plus 10,000 people/links. Global open connections, two marriage existence tests, two side projections, sibling self-joins and correlated account/block sets depend on pruning/join estimates. Ordinary no-private-branch families can still reach this path.
- **Index:** edges, accounts/persons PK, membership account/family and person indexes exist. Migration 154 also supplies family_a and family_b indexes; its partial pair index covers ASKED, not the ANSWERED/open predicate.
- **Smallest repair:** select the viewer's active home memberships first; for each, use separate fenced connection probes for `family_a` and `family_b`, retaining exactly the existing side rows. Use the existing side-family indexes from migration 154. Apply standing-marriage and block checks to that reduced relation. Keep existing NOT IN unless replacing its null behavior has been proved; it is not the leading problem here.
- **Confidence:** medium; predicate pushdown may already save the standalone form.

### 10. Batch private-branch block check still joins on two directions with OR

- **Location:** `services/api/src/database/repositories/branch-wall.ts:94–98` (`blocked_near` in `hiddenReadersSql`, batch variant).
- **Asked:** batched hidden-person decisions, including several-family feed visibility.
- **Size/risk:** thousands of household account rows × thousands of blocks across a large deployment. Even after batching account sets, this OR join can regress to repeated block scans with poor estimates.
- **Index:** chat_blocks has ordered blocker/blocked primary key (migration 012); it can serve a complete directional pair but does not guarantee a good OR join plan.
- **Smallest repair:** two separate fenced pair-equality probes, one per direction, then retain the existing DISTINCT `(viewer_id,id)` result. Do not use UNION ALL without that deduplication, or change the reader/family partition key.
- **Confidence:** medium-high structural match; lower expected impact than full graph walks.

## Checked and not flagged as another copy of the failure

- `tree-reader.ts:37–54`: the supplied working-tree repair has four separate fenced endpoint probes and a fenced person lookup. Correct pattern for the reported failure. Not a claim that every remaining aggregate in that statement is optimal.
- `family-circles.service.ts:174` (`severalCircleSetsSql`): recursive expansions use prebuilt parent/child/step JSON maps, rather than rescan an unindexed edge CTE per step. Initial set construction and later joins can still be large; this is not the same recursive scan defect.
- Search candidate function `database/migrations/052_indexed_person_search.sql:8–23`: separate UNION arms for names, village and birth place, with corresponding GIN indexes (042/052). The name OR is on indexed expressions of one table, not a two-table OR join. `person.repository.ts:412,478–481` consumes candidates and uses person-indexed, LIMIT-bearing lateral name lookups. Score lookup at 414 also has 054's person index. Broad/empty search can remain linear; no evidence here warrants calling it the original failure.
- Duplicate parent/name enrichment `duplicate.repository.ts:426–436`: batches candidate IDs with ANY and has endpoint/name indexes; not one SQL request per candidate. Pair lookup at 95 has two complete pair equalities, unlike the unbounded candidate join at 321.
- Connected presentation `connected-view.ts:82–91`: links among already selected IDs use separate parent/spouse statements with endpoint ANY filters. No recursive OR join. The expensive upstream permission candidate is finding 9.
- Family-code tree link reads `family-code-join-tree.ts:133–153`: family/visible-ID bounded reads, separate link tables. Issuer/count/revoke queries in `genealogy/family-codes.service.ts` are scoped lookups, not graph expansion. Names/count concern is finding 8.
- Dispatcher `notification-dispatcher.service.ts:423–455,719–755,787–800`: starts with a particular outbox/message/recipient, then saved recipient sets; it does not enumerate accounts through the reminder OR join. Quiet-coalescing lookup has migrations 091 and 177; dispatch outbox/recipient indexes are in 007. Correlated authorization remains intentional. No separate high-confidence cold-plan defect established in these checked statements.
- `calendar_hidden_event_hosts` in migration 165: procedural no-private-branch gate and function-local JIT setting are deliberate protections. When private branches exist the supplied graph SQL still inherits finding 2; the wrapper does not fix join estimates.
- `calendar_recurrence_current` in 048 and the family overload in 170: anchored to a rule ID; endpoint exclusions compare two complete pairs against edge indexes. Not an all-account OR join.
- `generations.ts:34–46`: already separates four parameterized directions under a lateral UNION; significantly better than the original OR. It lacks the explicit OFFSET/person fence, so not a proven no-statistics guarantee. Migration 156's large repair is one-off and builds an indexed temporary edge table; excluded from the runtime ranking.
- `genealogy-import/import-target-graph.ts:117`: bounded bulk parent-edge read, not a per-row recursive join. Import writes can still invoke finding 7's row triggers.
- NOT IN checks inspected in branch-wall (103,203,223), family-door (113), confirmation feeds and several-feed: many operate on non-null graph IDs or already materialized sets. NOT IN alone is insufficient evidence of a bad plan. Large materialized anti-sets can spill/repeat; prefer NOT EXISTS only after proving RHS and LHS null semantics. No speculative null-changing rewrite is recommended.

## Coverage and hand-off

Looked first at circles/visibility, duplicate repository, distant-join branch checks, family-code names tree, search repository/function, event audience, dispatcher and connected view. Searched all of `services/api/src` and migration SQL for recursive walks, link joins, join OR and NOT IN; inspected relevant function/trigger definitions and index migrations. This is a targeted source audit, not an assertion that every SQL string was exhaustively analyzed.

No backend entry point named “family book” or “big-family code” was found by those names. The complete family-code names tree/count and generation/bulk-link paths were checked as the closest source matches; coverage of a separately named UI feature is unresolved rather than silently certified.

Story: STAT-121. Branch observed: `agent/FIX-118`; no branch or commit created because the explicit task permits writing only this document. Files written: `docs/redesign/STAT-121.md`. Tests added: none (report only). Old-code failure proof, typecheck, database tests and measured ranking: not run/not available by instruction. Follow-up implementation should first validate these hypotheses on disposable fictional fixtures with absent statistics, then compare returned rows, multiplicity, ordering, null behavior and refusal behavior against the old statements. No repair was implemented.
