-- Verify admin-only question write RPCs as authenticated roles without weakening answer-key isolation.
BEGIN;
INSERT INTO public.subjects(id,name,slug,description,is_active)
VALUES('00000000-0000-4000-8000-000000000020','Admin RPC Test','admin-rpc-test','Temporary test subject',true);

SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002',true);
SELECT set_config(
  'audit.created_question_id',
  public.create_question_with_answer(
    '00000000-0000-4000-8000-000000000020',
    'Admin RPC creation test','A','B','C','D','B'
  )::text,
  true
);
SELECT public.import_questions_with_answers(
  '00000000-0000-4000-8000-000000000020',
  jsonb_build_array(
    jsonb_build_object('id',gen_random_uuid(),'question_text','Legacy import test question','option_a','A','option_b','B','option_c','C','option_d','D','correct_option','A')
  )
);
SELECT public.import_questions_with_answers_report(
  '00000000-0000-4000-8000-000000000020',
  jsonb_build_array(
    jsonb_build_object('id',gen_random_uuid(),'question_text','Duplicate prompt A','option_a','A','option_b','B','option_c','C','option_d','D','correct_option','A'),
    jsonb_build_object('id',gen_random_uuid(),'question_text',' duplicate   prompt a!!! ','option_a','A','option_b','B','option_c','C','option_d','D','correct_option','B')
  )
);
SELECT public.admin_update_question_with_answer(
  current_setting('audit.created_question_id')::uuid,
  'Edited admin question','A1','B1','C1','D1','C',false
);
RESET ROLE;

-- Verify committed operations as the database owner, not as an authenticated API user.
DO $$
DECLARE
  v_question_id uuid := current_setting('audit.created_question_id')::uuid;
BEGIN
  IF private.normalize_question_prompt('Duplicate prompt A')
     <> private.normalize_question_prompt(' duplicate   prompt a!!! ') THEN
    RAISE EXCEPTION 'Duplicate prompt normalization is inconsistent';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.question_answers
    WHERE question_id=v_question_id AND correct_option='C'
  ) THEN
    RAISE EXCEPTION 'Admin create/update did not persist the correct answer key';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.questions
    WHERE id=v_question_id AND question_text='Edited admin question' AND NOT is_published
  ) THEN
    RAISE EXCEPTION 'Admin question edit/publish state did not persist';
  END IF;
  IF (SELECT count(*) FROM public.questions
      WHERE subject_id='00000000-0000-4000-8000-000000000020'
        AND private.normalize_question_prompt(question_text)='duplicate prompt a') <> 1 THEN
    RAISE EXCEPTION 'Duplicate prompt was inserted more than once';
  END IF;
  IF (SELECT count(*) FROM public.question_answers a
      JOIN public.questions q ON q.id=a.question_id
      WHERE q.subject_id='00000000-0000-4000-8000-000000000020') <> 3 THEN
    RAISE EXCEPTION 'One or more admin imports did not create an answer key';
  END IF;
END;
$$;

SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',true);
DO $$
BEGIN
  BEGIN
    PERFORM public.create_question_with_answer(
      '00000000-0000-4000-8000-000000000020','Student RPC denial test','A','B','C','D','A'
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

  BEGIN
    PERFORM public.import_questions_with_answers_report(
      '00000000-0000-4000-8000-000000000020','[]'::jsonb
    );
    RAISE EXCEPTION 'Student unexpectedly executed the duplicate-report import';
  EXCEPTION WHEN SQLSTATE '42501' THEN NULL;
  END;
END;
$$;
RESET ROLE;
ROLLBACK;
