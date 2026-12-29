import { BS_CALENDAR_YEARS, bsToAdApproved } from '@kashyap/localization';

/** Only the application's approved calendar rows; provisional years stay unavailable. */
export function confirmationCalendarSql(): string {
  const years=Object.entries(BS_CALENDAR_YEARS).flatMap(([year,data])=>{
    const start=bsToAdApproved(Number(year),1,1);
    return start ? [`(${year},DATE '${new Date(start.getTime()+20700000).toISOString().slice(0,10)}',ARRAY[${data.months.join(',')}])`] : [];
  });
  return `birth_calendar(year,first_day,months) AS (VALUES ${years.join(',')})`;
}

export const confirmationBsYearSql=(day:string,year:string):string=>
  `COALESCE(CASE WHEN ${year} ~ '^[0-9]+$' THEN NULLIF(${year},'0')::int END,CASE WHEN ${day} ~ '^[0-9]{4}' THEN substring(${day},1,4)::int END)`;

/** Matches selfReportedAdBirthDate: an unapproved BS day has no AD projection. */
export function confirmationBsDaySql(day:string):string {
  return `(CASE WHEN ${day} ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' THEN (SELECT c.first_day+COALESCE((SELECT sum(d)::int FROM unnest(c.months) WITH ORDINALITY m(d,n) WHERE n<substring(${day},6,2)::int),0)+substring(${day},9,2)::int-1
    FROM birth_calendar c WHERE ${day} ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
      AND c.year=substring(${day},1,4)::int AND substring(${day},6,2)::int BETWEEN 1 AND 12
      AND substring(${day},9,2)::int BETWEEN 1 AND c.months[substring(${day},6,2)::int]) END)`;
}

function adDaySql(day:string):string {
  return `(CASE WHEN ${day} ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' THEN (SELECT start+(substring(${day},9,2)::int-1) FROM (
    SELECT make_date(substring(${day},1,4)::int,substring(${day},6,2)::int,1) AS start
    WHERE ${day} ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' AND substring(${day},1,4)::int BETWEEN 1 AND 9999
      AND substring(${day},6,2)::int BETWEEN 1 AND 12) valid
    WHERE substring(${day},9,2)::int BETWEEN 1 AND extract(day FROM start+INTERVAL '1 month'-INTERVAL '1 day')::int) END)`;
}

/** minorFromBirthFacts, including unknown age and its existing year-only fallback. */
export function confirmationMinorSql(ad:string,year:string,profile:string):string {
  const self=`${profile}->'personalProfile'->'birthDate'`;
  const own=`CASE WHEN ${self}->>'calendar'='BS' THEN ${confirmationBsDaySql(`${self}->>'value'`)} WHEN ${self}->>'calendar'='AD' THEN ${adDaySql(`${self}->>'value'`)} END`;
  return `(SELECT CASE WHEN day>(CURRENT_TIMESTAMP AT TIME ZONE 'Asia/Kathmandu')::date THEN NULL WHEN day IS NOT NULL THEN day>cutoff
    WHEN c.year IS NOT NULL THEN CASE WHEN c.first_day+(SELECT sum(d)::int FROM unnest(c.months) d)-1<=cutoff THEN FALSE WHEN c.first_day>cutoff THEN TRUE ELSE NULL END
    WHEN ${year} IS NOT NULL THEN CASE WHEN extract(year FROM CURRENT_TIMESTAMP AT TIME ZONE 'Asia/Kathmandu')-(${year}-56)>=19 THEN FALSE
      WHEN extract(year FROM CURRENT_TIMESTAMP AT TIME ZONE 'Asia/Kathmandu')-(${year}-56)<=17 THEN TRUE ELSE NULL END
    ELSE NULL END
    FROM (SELECT COALESCE(${ad},${own}) AS day,((CURRENT_TIMESTAMP AT TIME ZONE 'Asia/Kathmandu')::date-INTERVAL '18 years')::date AS cutoff) facts
    LEFT JOIN birth_calendar c ON c.year=${year})`;
}

export function confirmationAdultSql(account:string,person:string):string {
  const year=confirmationBsYearSql(`${person}.birth_date_bs`,`${person}.birth_year_bs::text`);
  const day=`COALESCE(${person}.birth_date_ad,${confirmationBsDaySql(`${person}.birth_date_bs`)})`;
  return `(${account}.is_active AND NOT ${account}.is_suspended AND ${account}.deleted_at IS NULL
    AND (${account}.is_phone_verified OR ${account}.created_by_qr_at IS NOT NULL OR EXISTS(SELECT 1 FROM account_email_identities verified WHERE verified.user_id=${account}.id AND verified.verified_at IS NOT NULL))
    AND ${person}.is_claimed AND NOT ${person}.is_archived AND ${person}.living_status<>'DECEASED'
    AND ((${day} IS NULL AND ${year} IS NULL) OR ${confirmationMinorSql(day,year,"'{}'::jsonb")} IS FALSE)
    AND ${confirmationMinorSql(day,year,`${account}.unlinked_profile`)} IS FALSE)`;
}
