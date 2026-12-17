-- Reverse of wp01_cpa_authorization.sql (tests that rebuild R0 rows undo the WP-01 migrations).
DELETE FROM public.tfai_tool WHERE name IN ('cpa_authorization_record', 'cpa_authorization_list',
                                            'cpa_authorization_draft');
DROP FUNCTION public.tfai_tool_cpa_authorization_draft(jsonb);
DROP FUNCTION public.tfai_cpa_authorization_template();
DROP FUNCTION public.tfai_tool_cpa_authorization_list(jsonb);
DROP FUNCTION public.tfai_tool_cpa_authorization_record(jsonb);
DROP FUNCTION public.tfai_cpa_authorization_json(public.tfai_cpa_authorization);
DROP TABLE public.tfai_cpa_authorization;
