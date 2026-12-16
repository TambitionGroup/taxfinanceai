# Historical runs and red-stage evidence

[Run_Register.tsv](Run_Register.tsv) indexes 27 validator/environment pairs. One individually inspected pair is classified PARTIAL (676/678 reported passes, two environment-optional skips, pytest/smoke exits zero); 26 pairs remain UNKNOWN pending individual review. Historical builder evidence, no independent rerun. Original run directory suffix is not necessarily the tested commit.

## Failing-first artifacts (8)

- [evidence/h2/I1_failing_first_58dc729.log](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/evidence/h2/I1_failing_first_58dc729.log)
- [evidence/h2/I2_failing_first_0dd4b7f.log](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/evidence/h2/I2_failing_first_0dd4b7f.log)
- [evidence/h2/I3_failing_first_1ccac03.log](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/evidence/h2/I3_failing_first_1ccac03.log)
- [evidence/h2/I4_failing_first_0808725.log](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/evidence/h2/I4_failing_first_0808725.log)
- [evidence/h2/I5_failing_first_d6612dd.log](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/evidence/h2/I5_failing_first_d6612dd.log)
- [evidence/h2/R22_failing_first_c27ed11.log](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/evidence/h2/R22_failing_first_c27ed11.log)
- [evidence/h2/R23_failing_first_3bf01bb.log](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/evidence/h2/R23_failing_first_3bf01bb.log)
- [evidence/h2/R24_failing_first_e3e7561.log](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/evidence/h2/R24_failing_first_e3e7561.log)

These are indexed by original filenames. Individual failure outcomes, root causes, original exit and positive retest linkage remain UNKNOWN until logs are reviewed; filenames alone do not establish results. Preserve every artifact even after a later successful run. Historical Docker attempt BLOCKED; Compose test NOT_TESTED; see [environment](https://github.com/walter-luo/taxfinanceai/blob/d0c58b10bbd1e27a05970911a064d1f9dee7da72/evidence/ENVIRONMENT.md).
