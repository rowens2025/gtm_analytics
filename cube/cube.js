/**
 * Cube configuration.
 *
 * Deliberately thin. The model lives in `model/`, credentials come from the
 * environment, and this file only carries the two things that are genuinely
 * deployment concerns: how pre-aggregations get refreshed, and how a request is
 * authorised.
 */

module.exports = {
  // Pre-aggregations are built into Cube Store (see docker-compose.yml). The
  // refresh worker only runs when this is on — without it the rollups defined in
  // the model are compiled but never materialised, and every query silently
  // falls through to Postgres.
  scheduledRefreshTimer: process.env.CUBEJS_REFRESH_WORKER === 'true' ? 60 : false,

  /**
   * Read-only by construction: the API key grants query access and nothing more.
   * Cube never issues DDL or DML from a query, and the warehouse role it connects
   * with should be the read-only one (see warehouse/02_readonly_role.sql).
   *
   * For a multi-tenant deployment this is also where row-level security would
   * live — returning a securityContext that the model references via
   * `{ COMPILE_CONTEXT }` or a `queryRewrite`. This project has one tenant, so
   * there is nothing to scope and pretending otherwise would be theatre.
   */
  checkAuth: (req, auth) => {
    const expected = process.env.CUBEJS_API_SECRET;
    if (!expected) return; // dev mode, playground open
    const provided = (auth || '').replace(/^Bearer\s+/i, '');
    if (provided !== expected) {
      throw new Error('Unauthorized');
    }
  },
};
