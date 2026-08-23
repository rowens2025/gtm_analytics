{#
  Snapshot of each opportunity's current stage and amount.

  In a live system this is the safety net under the stage-change log: if the CRM
  ever stops emitting field history (a permissions change, an integration
  upgrade, a sandbox refresh), pipeline history would silently stop being
  reconstructable. This snapshot keeps accumulating regardless, so the daily
  pipeline snapshot can still be rebuilt from it.

  It is `timestamp` strategy on the modified date where one exists, falling back
  to `check` on the fields that actually matter for pipeline.
#}

{% snapshot opportunity_stage_snapshot %}

{{
    config(
        target_schema='gtm_snapshots',
        unique_key='opportunity_id',
        strategy='check',
        check_cols=['stage_name', 'amount', 'close_date', 'is_won', 'is_closed', 'owner_id']
    )
}}

select
    opportunity_id,
    account_id,
    owner_id,
    stage_name,
    amount,
    opportunity_type,
    close_date,
    is_won,
    is_closed
from {{ ref('stg_salesforce__opportunities') }}

{% endsnapshot %}
