-- Reverse of wp01_settings_rendition.sql (tests that rebuild R0 rows undo the WP-01 migrations).
DROP FUNCTION public.tfai_op_settings_rendition_commit(jsonb);
DROP FUNCTION public.tfai_op_settings_rendition_due(jsonb);
DROP FUNCTION public.tfai_settings_rendition_text(public.tfai_settings_version);
DROP FUNCTION public.tfai_settings_rendition_value(jsonb);
DROP TABLE public.tfai_settings_rendition;
DROP POLICY tfai_settings_version_svc_select ON public.tfai_settings_version;
REVOKE SELECT ON public.tfai_settings_version FROM tfai_svc;
