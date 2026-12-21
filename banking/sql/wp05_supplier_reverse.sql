-- Reverse of wp05_supplier.sql: no supplier documents, classes or proposal links; no remuneration flag on statement
-- lines; schema head 26. Refused once a supplier document exists (product rule 5: the schema never drops business
-- history; only the Owner's reset clears a company).
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;  -- forced RLS: the tables are visible to the K3 role
DO $chk$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_supplier_document)
     OR EXISTS (SELECT 1 FROM public.tfai_user_decision WHERE tool = 'supplier_document_classify') THEN
    RAISE EXCEPTION 'E-SUPPLIER-HISTORY: supplier documents exist; the WP-05 increment F migration is not reversed';
  END IF;
END
$chk$;
RESET ROLE;
DROP TRIGGER tfai_line_class_remuneration ON public.tfai_line_class;
SET LOCAL ROLE tfai_svc;
DROP FUNCTION public.tfai_tool_supplier_document_register(jsonb), public.tfai_tool_supplier_document_classify(jsonb),
  public.tfai_tool_supplier_document_propose(jsonb), public.tfai_tool_supplier_document_get(jsonb),
  public.tfai_supdoc_get_do(uuid, jsonb), public.tfai_supdoc_propose_link_do(uuid, bigint, uuid, uuid, integer),
  public.tfai_supdoc_propose_plan_do(uuid, bigint, jsonb), public.tfai_supdoc_classify_do(uuid, bigint, jsonb),
  public.tfai_supdoc_register_do(uuid, bigint, jsonb), public.tfai_supdoc_json(uuid, uuid),
  public.tfai_supdoc_account_known(uuid, text), public.tfai_supdoc_duplicates(uuid, public.tfai_supplier_document),
  public.tfai_supdoc_class_write(uuid, uuid, jsonb, bigint), public.tfai_supdoc_class(uuid, uuid),
  public.tfai_supdoc_auto(uuid, public.tfai_supplier_document),
  public.tfai_supdoc_payment_line(uuid, public.tfai_supplier_document), public.tfai_supplier_words(text),
  public.tfai_supplier_key(text), public.tfai_line_class_remuneration(),
  public.tfai_raise_once(uuid, text, text, text, uuid, jsonb), public.tfai_remuneration_words(text),
  public.tfai_decision_subject_supdoc_class(uuid, jsonb);
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
DELETE FROM public.tfai_user_decision_tool WHERE tool = 'supplier_document_classify';
DELETE FROM public.tfai_tool WHERE name IN ('supplier_document_register', 'supplier_document_classify',
                                            'supplier_document_propose', 'supplier_document_get');
DROP TABLE public.tfai_supplier_doc_proposal;
DROP TABLE public.tfai_supplier_doc_class;
DROP TABLE public.tfai_supplier_document;
DELETE FROM public.tfai_evidence_ref_key WHERE key IN ('document_id', 'basis', 'other_document_id', 'line_id', 'matched');
DELETE FROM tfai_bk.table_class WHERE tbl IN ('tfai_supplier_document', 'tfai_supplier_doc_class',
                                               'tfai_supplier_doc_proposal');
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 26;
UPDATE public.tfai_instance SET schema_head = 26;
