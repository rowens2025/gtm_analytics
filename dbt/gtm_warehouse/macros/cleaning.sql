{#
  Cleaning macros used throughout staging.

  Raw lands as text because that is what a CSV/API export gives you. Every macro
  here has a matching piece of mess in the generator: `parse_date` exists because
  the CRM exports CloseDate in four different human formats, `parse_money`
  because Amount sometimes arrives as "$112,000.00", `normalize_label` because
  categoricals drift between "Municipal", "municipal" and "  Municipal ".

  Keeping them as macros rather than inline SQL means the rule is defined once
  and every staging model demonstrably applies the same one.
#}

{% macro clean_text(column) -%}
    nullif(btrim({{ column }}), '')
{%- endmacro %}


{% macro normalize_label(column) -%}
    {#- Title-cases a categorical after trimming, so "  MUNICIPAL " and
        "municipal" both land as "Municipal". Safe for every categorical in this
        project except stage names, which contain "RFP" — use normalize_stage. -#}
    initcap(lower(btrim({{ column }})))
{%- endmacro %}


{% macro normalize_stage(column) -%}
    {#- Stage names need an explicit map: initcap would turn "RFP/Proposal" into
        "Rfp/Proposal". Anything unrecognised is passed through trimmed so it
        shows up in the accepted_values test rather than being silently lost. -#}
    case lower(btrim({{ column }}))
        when 'prospecting'       then 'Prospecting'
        when 'qualification'     then 'Qualification'
        when 'rfp/proposal'      then 'RFP/Proposal'
        when 'pilot'             then 'Pilot'
        when 'legal/procurement' then 'Legal/Procurement'
        when 'closed won'        then 'Closed Won'
        when 'closed lost'       then 'Closed Lost'
        else nullif(btrim({{ column }}), '')
    end
{%- endmacro %}


{% macro parse_money(column) -%}
    {#- "$112,000.00" / "112000" / "" / "-15000" -> numeric or null. -#}
    nullif(regexp_replace(btrim({{ column }}), '[$,]', '', 'g'), '')::numeric
{%- endmacro %}


{% macro parse_date(column) -%}
    {#- The CRM and marketing exports render dates in whichever format the
        exporting user's locale produced. Anything unparseable becomes null
        rather than erroring the build. -#}
    case
        when btrim({{ column }}) ~ '^\d{4}-\d{2}-\d{2}'          then substring(btrim({{ column }}) from 1 for 10)::date
        when btrim({{ column }}) ~ '^\d{2}/\d{2}/\d{4}$'         then to_date(btrim({{ column }}), 'MM/DD/YYYY')
        when btrim({{ column }}) ~ '^\d{4}/\d{2}/\d{2}$'         then to_date(btrim({{ column }}), 'YYYY/MM/DD')
        when btrim({{ column }}) ~ '^\d{2}-[A-Za-z]{3}-\d{4}$'   then to_date(btrim({{ column }}), 'DD-Mon-YYYY')
        when btrim({{ column }}) ~ '^[A-Za-z]{3} \d{2}, \d{4}$'  then to_date(btrim({{ column }}), 'Mon DD, YYYY')
    end
{%- endmacro %}


{% macro parse_timestamp(column) -%}
    {#- Full timestamps where the source kept them, midnight where the value was
        re-rendered as a bare date. -#}
    case
        when btrim({{ column }}) ~ '^\d{4}-\d{2}-\d{2}[ T]\d{2}:\d{2}' then btrim({{ column }})::timestamp
        else {{ parse_date(column) }}::timestamp
    end
{%- endmacro %}


{% macro parse_bool(column) -%}
    case lower(btrim({{ column }}))
        when 'true' then true when 't' then true when '1' then true
        when 'false' then false when 'f' then false when '0' then false
    end
{%- endmacro %}


{% macro analysis_end_date() -%}
    {#- One place decides "today" for the whole warehouse. -#}
    cast('{{ var("analysis_end_date") }}' as date)
{%- endmacro %}
