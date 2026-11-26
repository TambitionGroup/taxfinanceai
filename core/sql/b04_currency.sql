-- B-04 core: shipped currency reference table (FSD 0.3 §3.1; R-GLOBAL: runtime SELECT only,
-- changed only by migration). Executed by tfai_migrator.
INSERT INTO public.tfai_currency (code, exponent, name, table_version) VALUES
  ('CAD', 2, 'Canadian dollar', 1), ('USD', 2, 'US dollar', 1), ('EUR', 2, 'Euro', 1),
  ('GBP', 2, 'Pound sterling', 1), ('JPY', 0, 'Japanese yen', 1);
REVOKE ALL ON public.tfai_currency FROM PUBLIC;
GRANT SELECT ON public.tfai_currency TO tfai_app;
