-- Reverse of WP-01 migration proposals/0003_wp01_field_rules: removes the WP-01 field rule objects (the call contract
-- is restored first by the reverse of api/0012_wp01_api_call, which depends on this migration).
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
DROP FUNCTION public.tfai_refusal_detail(text);
DROP FUNCTION public.tfai_refuse(text, jsonb);
DROP FUNCTION public.tfai_field_require(text, jsonb);
DROP FUNCTION public.tfai_field_valid(text, jsonb);
DROP FUNCTION public.tfai_field_scalar(jsonb);
DROP FUNCTION public.tfai_iso_date(text);
DROP FUNCTION public.tfai_today();
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
ALTER TABLE public.tfai_tool DROP COLUMN params;
DROP TABLE public.tfai_field_rule;
