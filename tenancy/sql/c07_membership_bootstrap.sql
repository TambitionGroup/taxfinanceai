-- C-07 (QA-S01-005; FSD 0.3 FC-01.08, T01-30). Executed by tfai_migrator (table owner).
-- Own-membership bootstrap without a validated company context is narrowed to
-- the caller's own ACTIVE memberships: a revoked member reads no row of a
-- company it no longer belongs to, even with a forged company context. With a
-- validated context the policy is unchanged (that company's rows only).
ALTER POLICY membership_app_select ON public.tfai_membership
  USING (
    company_id = (SELECT public.tfai_ctx_company_id())
    OR ((SELECT public.tfai_ctx_company_id()) IS NULL
        AND user_id = (SELECT public.tfai_ctx_user_id())
        AND status = 'ACTIVE')
  );
