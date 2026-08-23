-- Type-2 account history, derived from the CDC change log.
--
-- This is the model the README's "history comes from change logs, not snapshots"
-- point is about. A dbt snapshot started today could only capture change from
-- today forward; the two years of history that NRR and the pipeline snapshot
-- need has to be *reconstructed* from `account_change_log`, which is exactly
-- what happens here:
--
--   1. Each field's starting value is the `old_value` of its earliest change
--      (or the current value, for fields that never moved).
--   2. Every change opens a new version at its effective date.
--   3. Versions from different fields are merged onto one account timeline and
--      the gaps filled by last-observation-carried-forward (the classic
--      gaps-and-islands `count() over` trick — Postgres has no IGNORE NULLS).
--   4. valid_to is the next version's valid_from, minus a day.

with accounts as (

    select * from {{ ref('stg_salesforce__accounts') }}

),

changes as (

    select * from {{ ref('stg_salesforce__account_changes') }}
    where field_name in ('Tier__c', 'Funding_Source__c', 'Segment__c')

),

-- The tracked fields in long form, carrying today's value as the fallback.
current_values as (

    select account_id, 'Tier__c'           as field_name, tier           as current_value from accounts
    union all
    select account_id, 'Funding_Source__c' as field_name, funding_source as current_value from accounts
    union all
    select account_id, 'Segment__c'        as field_name, segment        as current_value from accounts

),

-- What each field looked like before it ever changed.
first_change as (

    select distinct on (account_id, field_name)
        account_id,
        field_name,
        old_value
    from changes
    order by account_id, field_name, effective_date

),

opening_version as (

    select
        cv.account_id,
        cv.field_name,
        a.created_at::date                              as valid_from,
        coalesce(fc.old_value, cv.current_value)        as field_value
    from current_values cv
    join accounts a       on a.account_id = cv.account_id
    left join first_change fc
           on fc.account_id = cv.account_id
          and fc.field_name = cv.field_name

),

field_versions as (

    select account_id, field_name, valid_from, field_value from opening_version

    union all

    select account_id, field_name, effective_date as valid_from, new_value as field_value
    from changes

),

-- One row per account per date on which *anything* changed.
boundaries as (

    select distinct account_id, valid_from from field_versions

),

pivoted as (

    select
        b.account_id,
        b.valid_from,
        max(case when v.field_name = 'Tier__c'           then v.field_value end) as tier_at_boundary,
        max(case when v.field_name = 'Funding_Source__c' then v.field_value end) as funding_source_at_boundary,
        max(case when v.field_name = 'Segment__c'        then v.field_value end) as segment_at_boundary
    from boundaries b
    left join field_versions v
           on v.account_id = b.account_id
          and v.valid_from = b.valid_from
    group by b.account_id, b.valid_from

),

-- Last-observation-carried-forward: a running count of non-nulls forms an
-- island id, and first_value within the island fills the gap.
islands as (

    select
        *,
        count(tier_at_boundary)           over (partition by account_id order by valid_from) as tier_island,
        count(funding_source_at_boundary) over (partition by account_id order by valid_from) as funding_island,
        count(segment_at_boundary)        over (partition by account_id order by valid_from) as segment_island
    from pivoted

),

filled as (

    select
        account_id,
        valid_from,
        first_value(tier_at_boundary)
            over (partition by account_id, tier_island    order by valid_from) as tier,
        first_value(funding_source_at_boundary)
            over (partition by account_id, funding_island order by valid_from) as funding_source,
        first_value(segment_at_boundary)
            over (partition by account_id, segment_island order by valid_from) as segment
    from islands

)

select
    {{ dbt_utils.generate_surrogate_key(['account_id', 'valid_from']) }} as account_version_key,
    account_id,
    tier,
    funding_source,
    segment,
    valid_from,
    (lead(valid_from) over (partition by account_id order by valid_from) - 1) as valid_to,
    lead(valid_from) over (partition by account_id order by valid_from) is null as is_current,
    row_number() over (partition by account_id order by valid_from)      as version_number
from filled
