{#
  A real dbt snapshot on the current-state account record.

  Worth being precise about what this is and is not. dbt snapshots capture change
  *going forward from their first run* — they compare today's source row to what
  was stored last time. They cannot reconstruct history that happened before the
  snapshot existed.

  So this snapshot is not where the two years of account history come from; that
  is derived from the CDC change log in `int_account_scd`. This exists because it
  is the right tool for change that has not happened yet: from the first dbt run
  onward, any attribute drift in the source is captured here automatically,
  including on fields the change log does not track.

  Together they cover both directions in time — reconstruct the past from change
  events, capture the future with snapshots.
#}

{% snapshot accounts_snapshot %}

{{
    config(
        target_schema='gtm_snapshots',
        unique_key='account_id',
        strategy='check',
        check_cols=['contract_type', 'segment', 'region', 'funding_source', 'tier', 'account_type'],
        invalidate_hard_deletes=True
    )
}}

select
    account_id,
    account_name,
    account_type,
    contract_type,
    segment,
    region,
    billing_state,
    funding_source,
    tier,
    jurisdiction_id,
    created_at
from {{ ref('stg_salesforce__accounts') }}

{% endsnapshot %}
