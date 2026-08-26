"""Read the headline numbers back out of the marts.

Not a substitute for the dbt tests — this is the "does the warehouse actually say
something" check: if the baked-in signals survived modelling, they show up here.

    python scripts/smoke_check.py
"""
from __future__ import annotations

import io
import sys

import psycopg

sys.path.insert(0, ".")
from data_generator.load import connection_string  # noqa: E402

sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding="utf-8", errors="replace")

CHECKS: list[tuple[str, str]] = [
    ("ARR today", """
        select to_char(month_start, 'YYYY-MM') as month,
               count(*) as customers,
               to_char(sum(arr), 'FM$999,999,999') as arr
        from gtm_marts.fct_arr_snapshot
        where month_start = (select max(month_start) from gtm_marts.fct_arr_snapshot)
          and is_active
        group by 1
    """),
    ("ARR waterfall, last 12 months", """
        select to_char(sum(new_arr), 'FM$999,999,999') as new_arr,
               to_char(sum(expansion_arr), 'FM$999,999,999') as expansion,
               to_char(sum(reactivation_arr), 'FM$999,999,999') as reactivation,
               to_char(sum(contraction_arr), 'FM$999,999,999') as contraction,
               to_char(sum(churned_arr), 'FM$999,999,999') as churn,
               to_char(sum(net_change), 'FM$999,999,999') as net_new
        from gtm_marts.fct_arr_movement
        where month_start > (current_date - interval '12 months')
    """),
    ("Retention decomposition by contract type", """
        select slice_value as contract_type,
               to_char(start_arr, 'FM$999,999,999') as start_arr,
               round(100*expansion_pct, 1) as expansion_pts,
               round(100*contraction_pct, 1) as contraction_pts,
               round(100*churn_pct, 1) as churn_pts,
               round(100*nrr, 1) as nrr,
               round(100*grr, 1) as grr,
               retention_driver, sample_size
        from gtm_marts.fct_retention_bridge
        where slice_type = 'Contract type'
          and cohort_month = (select max(cohort_month) from gtm_marts.fct_retention_bridge)
        order by start_arr desc
    """),
    ("Foothold uplift, measured", """
        select contract_type,
               round(100*win_rate_without_foothold, 1) as win_pct_no_foothold,
               round(100*win_rate_with_foothold, 1) as win_pct_foothold,
               foothold_uplift as uplift_x,
               round(100*pct_leads_with_foothold, 1) as pct_footholded,
               sample_size, is_reliable
        from gtm_marts.fct_foothold order by foothold_uplift desc nulls last
    """),
    ("Segment funnel base rates", """
        select contract_type, has_foothold,
               lead_to_mql, mql_to_sql, sql_to_opportunity, opportunity_to_won,
               round(100*win_rate, 1) as win_pct,
               avg_acv, avg_cycle_days, sample_size, fallback_used
        from gtm_marts.fct_segment_funnel order by contract_type, has_foothold
    """),
    ("p_win_from_stage (Municipal)", """
        select stage_from, has_foothold, transition_probability, p_win_from_stage,
               avg_days_in_stage, sample_size, is_reliable
        from gtm_marts.fct_stage_conversion
        where contract_type = 'Municipal' order by stage_order, has_foothold
    """),
    ("Weighted pipeline", """
        select count(*) as open_deals,
               to_char(sum(amount), 'FM$999,999,999') as unweighted,
               to_char(sum(expected_acv), 'FM$999,999,999') as expected,
               round(100.0*sum(expected_acv)/nullif(sum(amount),0), 1) as blended_p_win_pct
        from gtm_marts.fct_pipeline_weighted
    """),
    ("Most expensive customers to acquire", """
        select account_id, contract_type, acquiring_source,
               to_char(first_arr, 'FM$999,999,999') as first_arr,
               to_char(total_cac, 'FM$999,999,999') as cac,
               cac_payback_months, had_foothold_at_close
        from gtm_marts.fct_customer_acquisition
        order by total_cac desc nulls last limit 5
    """),
    ("Biggest expanders", """
        select account_id, contract_type,
               to_char(expansion_arr, 'FM$999,999,999') as expansion,
               to_char(contraction_arr, 'FM$999,999,999') as contraction,
               to_char(net_expansion_arr, 'FM$999,999,999') as net,
               account_trajectory
        from gtm_marts.fct_expansion_leaderboard
        order by net_expansion_arr desc limit 5
    """),
    ("Where deals stall (open, stuck)", """
        select contract_type, stage_name, count(*) as stuck_deals,
               round(avg(days_in_stage)) as avg_days,
               round(avg(segment_avg_days_in_stage)) as segment_norm
        from gtm_marts.fct_opportunity_stage_history
        where is_stuck group by 1,2 order by stuck_deals desc limit 8
    """),
    ("CAC by lead source", """
        select acquiring_source, count(*) as customers,
               to_char(avg(total_cac), 'FM$999,999') as avg_cac,
               to_char(avg(first_arr), 'FM$999,999') as avg_first_arr,
               round(avg(cac_payback_months), 1) as avg_payback_months
        from gtm_marts.fct_customer_acquisition
        where acquiring_source is not null
        group by 1 order by avg(total_cac) desc
    """),
    ("White space by module", """
        select product_code, accounts_attached, eligible_accounts,
               round(100*attach_rate, 1) as attach_pct,
               to_char(whitespace_value, 'FM$999,999,999') as whitespace,
               to_char(whitespace_value_at_list, 'FM$999,999,999') as at_list,
               to_char(avg_whitespace_value_per_account, 'FM$999,999') as avg_each,
               thinnest_peer_sample as peers, is_reliable
        from gtm_marts.fct_whitespace_by_module order by whitespace_value desc
    """),
    ("Capture of the installed base, by contract type", """
        select contract_type, customers,
               to_char(captured_arr, 'FM$999,999,999') as captured,
               to_char(whitespace_arr, 'FM$999,999,999') as whitespace,
               round(100*capture_rate, 1) as capture_pct,
               round(100*capture_velocity, 2) as velocity_pct,
               months_to_saturation as runway_months,
               modules_captured_trailing_3m as mods_3m, is_reliable
        from gtm_marts.fct_market_capture
        where month_start = (select max(month_start) from gtm_marts.fct_market_capture)
        order by whitespace_arr desc
    """),
    ("Capture rate over time, whole portfolio", """
        select to_char(month_start, 'YYYY-MM') as month,
               sum(customers) as customers,
               to_char(sum(captured_arr), 'FM$999,999,999') as captured,
               to_char(sum(whitespace_arr), 'FM$999,999,999') as whitespace,
               round(100*sum(captured_arr)/nullif(sum(captured_arr+whitespace_arr),0), 1) as capture_pct,
               round(100*sum(captured_this_month)/nullif(sum(opening_whitespace_arr),0), 2) as velocity_pct
        from gtm_marts.fct_market_capture
        group by 1 order by 1 desc limit 6
    """),
    ("Market penetration, by region", """
        select region, jurisdictions, worked, live_customers, untouched,
               round(100*coverage_rate, 1) as coverage_pct,
               round(100*conversion_of_worked, 1) as won_of_worked_pct,
               round(100*penetration_rate, 1) as penetration_pct,
               to_char(expected_landed_arr, 'FM$999,999') as lands_at,
               to_char(total_market_value, 'FM$999,999,999,999') as market_value,
               round(100*value_capture_rate, 1) as value_captured_pct
        from gtm_marts.fct_market_penetration order by penetration_rate desc
    """),
    ("Inside the base versus outside it", """
        select 'Installed base (capture rate)' as measure,
               round(100*sum(captured_arr)/nullif(sum(captured_arr+whitespace_arr),0), 1) as pct_captured,
               to_char(sum(captured_arr+whitespace_arr), 'FM$999,999,999,999') as denominator
        from gtm_marts.fct_market_capture
        where month_start = (select max(month_start) from gtm_marts.fct_market_capture)
        union all
        select 'Whole market (value capture rate)',
               round(100*sum(captured_arr)/nullif(sum(total_market_value),0), 1),
               to_char(sum(total_market_value), 'FM$999,999,999,999')
        from gtm_marts.fct_market_penetration
    """),
    ("Warmest jurisdictions we do not bill", """
        select target_priority, jurisdiction_name, region, market_status,
               coalesce(contract_type, '(unknown)') as contract_type,
               live_neighbour_customers as live_neighbours, neighbours,
               to_char(expected_landed_arr, 'FM$999,999') as lands_at,
               round(100*expected_win_rate, 1) as win_pct,
               to_char(expected_value, 'FM$999,999') as expected_value,
               win_rate_basis
        from gtm_marts.fct_jurisdiction_targets order by target_priority limit 8
    """),
    ("The target list by status", """
        select market_status, count(*) as jurisdictions,
               count(*) filter (where has_foothold) as with_live_neighbour,
               count(*) filter (where win_rate_basis = 'blended and foothold') as priced_on_blended_rate,
               to_char(sum(expected_value), 'FM$999,999,999') as expected_value_total
        from gtm_marts.fct_jurisdiction_targets group by 1 order by 2 desc
    """),
]


def main() -> None:
    with psycopg.connect(connection_string()) as conn:
        for label, sql in CHECKS:
            print(f"\n=== {label}")
            cur = conn.execute(sql)
            cols = [d[0] for d in cur.description]
            rows = cur.fetchall()
            widths = [max(len(c), *(len(str(r[i])) for r in rows)) if rows else len(c)
                      for i, c in enumerate(cols)]
            print("  " + "  ".join(c.ljust(w) for c, w in zip(cols, widths)))
            for r in rows:
                print("  " + "  ".join(str(v).ljust(w) for v, w in zip(r, widths)))


if __name__ == "__main__":
    main()
