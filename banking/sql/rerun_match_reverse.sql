-- Reverse of rerun_match.sql.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

DO $do$
DECLARE
  v_def text := pg_get_functiondef((SELECT p.oid FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = 'tfai_recon_run_do'));
  v_new text := $a$      -- WP-10: a bank line closed by a verified correction meets the entry that corrected it
      CONTINUE WHEN old.st = 'DISPOSITIONED' AND old.class = 'BANK_ONLY' AND cardinality(v_bset) = 1
                AND EXISTS (SELECT 1 FROM generate_series(1, nl) n WHERE NOT l_used[n] AND l_cur[n] = v_cur AND l_amt[n] = b_amt[v_bset[1]]
                             AND abs(l_date[n] - b_date[v_bset[1]]) <= 3)
                AND EXISTS (SELECT 1 FROM public.tfai_recon_decision d JOIN public.tfai_ledger_change_request c
                                 ON c.company_id = d.company_id AND d.reason = 'Corrected in the ledger: ' || c.token
                             WHERE d.company_id = p_company AND d.item_id = old.id AND d.decision = 'DISPOSITION');
$a$;
BEGIN
  IF (length(v_def) - length(replace(v_def, v_new, ''))) / length(v_new) <> 1 THEN RAISE EXCEPTION 'E-PATCH-ANCHOR: tfai_recon_run_do'; END IF;
  EXECUTE replace(v_def, v_new, '');
END
$do$;

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
UPDATE public.tfai_tool SET description = 'Earlier settings change proposals of the company, read only.' WHERE name = 'settings_change_list' AND description = 'The settings change proposals of the first release only, read only. A settings version that waits for the confirmation of the user is not listed here; settings_get shows it.';

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 59;
UPDATE public.tfai_instance SET schema_head = 59;
