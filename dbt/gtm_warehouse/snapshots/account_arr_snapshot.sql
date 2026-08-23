{#
  Monthly ARR per account, snapshotted.

  This is the classic "you cannot compute NRR without a snapshot" case. NRR needs
  a comparison between what a fixed cohort was worth at period start and what the
  same cohort is worth now — and a live subscriptions table only knows about now.

  Here the two-year history is reconstructed from effective-dated line items, so
  the snapshot is a forward-looking guarantee rather than the primary source: if
  billing were ever migrated and the effective dates were lost or rewritten (which
  is exactly what happens in a billing-system migration), the ARR history captured
  here survives it.
#}

{% snapshot account_arr_snapshot %}

{{
    config(
        target_schema='gtm_snapshots',
        unique_key='account_id',
        strategy='check',
        check_cols=['arr', 'seats', 'module_count']
    )
}}

select
    account_id,
    month_start                     as arr_month,
    arr,
    mrr,
    seats,
    module_count
from {{ ref('int_account_arr_monthly') }}
where month_start = (
    select max(month_start) from {{ ref('int_account_arr_monthly') }}
)

{% endsnapshot %}
