-- Read-only role for agent-facing query paths.
--
-- Every MCP query tool, and Cube itself, should connect as this role rather than
-- as the owner. The governance argument in the README is only worth anything if
-- the connection cannot write regardless of what the query says — validation in
-- application code is a good first line, but it is not the one that holds when a
-- tool definition is wrong.
--
-- Two writes are legitimately needed by the application (custom metric
-- definitions and saved forecast scenarios). Those go to two named tables owned
-- outside dbt, and the grant is scoped to exactly those tables — the read-only
-- role can insert there and nowhere else.
--
-- Run once, as neondb_owner:
--   psql "$GTM_DATABASE_URL" -f warehouse/02_readonly_role.sql
-- then put the resulting connection string in GTM_DATABASE_URL_READONLY.

-- ---------------------------------------------------------------------------
-- 1. The role.

do $$
begin
    if not exists (select 1 from pg_roles where rolname = 'gtm_readonly') then
        -- Change the password before running, or alter it afterwards.
        create role gtm_readonly with login password 'change-me-before-running';
    end if;
end
$$;

grant connect on database neondb to gtm_readonly;

-- ---------------------------------------------------------------------------
-- 2. Read on the marts, and nothing else.
--
-- Deliberately NOT granted on raw_* or gtm_staging: an agent has no business
-- reading un-modelled source data, and exposing it would mean every governance
-- claim about the semantic layer could be bypassed by querying around it.

grant usage on schema gtm_marts to gtm_readonly;
grant select on all tables in schema gtm_marts to gtm_readonly;

-- Future marts are covered automatically — otherwise every new dbt model would
-- silently be invisible to the MCP server until someone remembered to re-grant.
alter default privileges in schema gtm_marts
    grant select on tables to gtm_readonly;

-- ---------------------------------------------------------------------------
-- 3. The two application-owned write targets.
--
-- These are outside dbt on purpose. If dbt managed them, every run would drop
-- and recreate the tables, destroying metrics and scenarios created at runtime.

create schema if not exists gtm_app;
grant usage on schema gtm_app to gtm_readonly;

create table if not exists gtm_app.custom_metric_expressions (
    metric_key                  text primary key,
    metric_name                 text not null,
    metric_family               text not null default 'Custom',
    plain_english_definition    text not null,
    technical_definition        text not null,
    formula                     text not null,
    numerator_description       text,
    denominator_description     text,
    format_type                 text not null,
    includes                    text,
    excludes                    text,
    -- The governed expression, validated against an allow-list of marts and
    -- columns before it is ever stored. Never raw user SQL.
    source_view                 text not null,
    measure_expression          text not null,
    created_by                  text,
    created_at                  timestamptz not null default now(),
    constraint custom_metric_namespaced check (metric_key like 'custom\_\_%'),
    constraint custom_metric_format check (
        format_type in ('currency', 'percent', 'integer', 'days', 'ratio')
    )
);

comment on table gtm_app.custom_metric_expressions is
    'Metrics defined at runtime via the MCP define_custom_metric tool. Namespaced '
    'custom__* so a governed metric is always distinguishable from an ad-hoc one. '
    'Not managed by dbt: a dbt run would drop them.';

create table if not exists gtm_app.forecast_scenarios (
    scenario_id     text primary key,
    name            text not null,
    params          jsonb not null,
    result_summary  jsonb,
    created_by      text,
    created_at      timestamptz not null default now(),
    updated_at      timestamptz not null default now()
);

comment on table gtm_app.forecast_scenarios is
    'Saved what-if scenarios for the forecast engine. params is the full lever '
    'set so a scenario can be replayed exactly as it was run.';

create index if not exists forecast_scenarios_created_at_idx
    on gtm_app.forecast_scenarios (created_at desc);

grant select, insert, update on gtm_app.custom_metric_expressions to gtm_readonly;
grant select, insert, update on gtm_app.forecast_scenarios to gtm_readonly;

-- ---------------------------------------------------------------------------
-- 4. Make the denial explicit.
--
-- Postgres grants nothing by default, so these are belt-and-braces — but stating
-- them means a future `grant all` on the schema cannot quietly widen the role.

revoke create on schema gtm_marts from gtm_readonly;
revoke create on schema gtm_app from gtm_readonly;
