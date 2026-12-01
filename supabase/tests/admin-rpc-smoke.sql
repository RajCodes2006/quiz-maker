-- Exercise admin question writes and ensure students are rejected by DB-backed checks.
BEGIN;
INSERT INTO public.subjects(id,name,slug,description,is_active)
VALUES('00000000-0000-4000-8000-000000000020','Admin RPC Test','admin-rpc-test','Temporary test subject',true);

SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002',true);
DO $$
DECLARE qid uuid; result jsonb;
BEGIN
  qid:=public.create_question_with_answer(
    '00000000-0000-4000-8000-000000000020','Admin RPC creation test','A','B','C','D','B'
  );
  IF NOT EXISTS(SELECT 1 FROM public.question_answers WHERE question_id=qid AND correct_option='B') THEN
    RAISE EXCEPTION 'Admin question creation did not create its answer key';
  END IF;

  result:=public.import_questions_with_answers_report(
    '00000000-0000-4000-8000-000000000020',
    jsonb_build_array(
      jsonb_build_object('id',gen_random_uuid(),'question_text','Duplicate prompt A','option_a','A','option_b','B','option_c','C','option_d','D','correct_option','A'),
      jsonb_build_object('id',gen_random_uuid(),'question_text',' duplicate   prompt a!!! ','option_a','A','option_b','B','option_c','C','option_d','D','correct_option','B')
    )
  );
  IF (result->>'insertedCount')::integer<>1 OR (result->>'skippedCount')::integer<>1 THEN
    RAISE EXCEPTION 'Duplicate report incorrect: %',result;
  END IF;

  PERFORM public.admin_update_question_with_answer(qid,'Edited question','A1','B1','C1','D1','C',false);
  IF NOT EXISTS(SELECT 1 FROM public.questions WHERE id=qid AND NOT is_published)
     OR NOT EXISTS(SELECT 1 FROM public.question_answers WHERE question_id=qid AND correct_option='C') THEN
    RAISE EXCEPTION 'Admin question and answer update was not atomic';
  END IF;
END;
$$;

RESET ROLE;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',true);
DO $$
BEGIN
  BEGIN
    PERFORM public.create_question_with_answer(
      '00000000-0000-4000-8000-000000000020','Student denial test','A','B','C','D','A'
    );
    RAISE EXCEPTION 'Student unexpectedly created a question';
  EXCEPTION WHEN SQLSTATE '42501' THEN NULL;
  END;

  BEGIN
    PERFORM public.import_questions_with_answers(
      '00000000-0000-4000-8000-000000000020','[]'::jsonb
    );
    RAISE EXCEPTION 'Student unexpectedly imported questions';
  EXCEPTION WHEN SQLSTATE '42501' THEN NULL;
  END;
END;
$$;
RESET ROLE;
ROLLBACK;
