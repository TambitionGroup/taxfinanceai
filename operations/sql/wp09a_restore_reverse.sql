-- Reverse of wp09a_restore.sql: the restore functions and the attempt table. A database that holds a restore attempt
-- was a restore target; it is dropped, not migrated back.
DROP FUNCTION tfai_bk.restore_failed(text), tfai_bk.restore_finish(jsonb, uuid[]), tfai_bk.restore_load(text, jsonb),
  tfai_bk.restore_prepare(jsonb), tfai_bk.restore_begin(uuid, text, uuid), tfai_bk.restore_report(),
  tfai_bk.target_state(), tfai_bk.sequence_state(), tfai_bk.sequence_next(jsonb);
DROP TABLE tfai_bk.restore_attempt;
