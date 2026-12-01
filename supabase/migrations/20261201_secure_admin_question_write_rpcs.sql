-- Secure admin-only question write RPCs.
-- SECURITY DEFINER is required because hardened browser roles intentionally cannot SELECT questions.
-- Every call still verifies the caller's database-backed admin role.

CREATE OR REPLACE FUNCTION public.create_question_with_answer(
  p_subject_id uuid,
  p_question_text text,
  p_option_a text,
  p_option_b text,
  p_option_c text,
  p_option_d text,
  p_correct_option text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_question_id uuid;
BEGIN
  IF auth.uid() IS NULL OR NOT private.is_admin() THEN
    RAISE EXCEPTION 'Admin access required' USING errcode = '42501';
  END IF;

  IF p_subject_id IS NULL
     OR p_question_text IS NULL OR pg_catalog.length(pg_catalog.btrim(p_question_text)) < 5
     OR p_option_a IS NULL OR pg_catalog.btrim(p_option_a) = ''
     OR p_option_b IS NULL OR pg_catalog.btrim(p_option_b) = ''
     OR p_option_c IS NULL OR pg_catalog.btrim(p_option_c) = ''
     OR p_option_d IS NULL OR pg_catalog.btrim(p_option_d) = ''
     OR p_correct_option NOT IN ('A','B','C','D') THEN
    RAISE EXCEPTION 'Invalid question or answer data' USING errcode = '22023';
  END IF;

  INSERT INTO public.questions (
    subject_id, question_text, option_a, option_b, option_c, option_d, is_published
  ) VALUES (
    p_subject_id, p_question_text, p_option_a, p_option_b, p_option_c, p_option_d, true
  )
  RETURNING id INTO v_question_id;

  INSERT INTO public.question_answers(question_id, correct_option)
  VALUES (v_question_id, p_correct_option);

  RETURN v_question_id;
END;
$$;

REVOKE ALL ON FUNCTION public.create_question_with_answer(uuid,text,text,text,text,text,text)
FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_question_with_answer(uuid,text,text,text,text,text,text)
TO authenticated;

CREATE OR REPLACE FUNCTION public.import_questions_with_answers(
  p_subject_id uuid,
  p_rows jsonb
)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_count integer;
BEGIN
  IF auth.uid() IS NULL OR NOT private.is_admin() THEN
    RAISE EXCEPTION 'Admin access required' USING errcode = '42501';
  END IF;

  IF p_subject_id IS NULL
     OR p_rows IS NULL
     OR pg_catalog.jsonb_typeof(p_rows) <> 'array'
     OR pg_catalog.jsonb_array_length(p_rows) < 1
     OR pg_catalog.jsonb_array_length(p_rows) > 500 THEN
    RAISE EXCEPTION 'Invalid import payload' USING errcode = '22023';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.subjects WHERE id = p_subject_id) THEN
    RAISE EXCEPTION 'Selected subject was not found' USING errcode = '22023';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM pg_catalog.jsonb_array_elements(p_rows) AS entry
    WHERE entry ->> 'id' IS NULL
       OR entry ->> 'question_text' IS NULL
       OR pg_catalog.length(pg_catalog.btrim(entry ->> 'question_text')) < 5
       OR entry ->> 'option_a' IS NULL OR pg_catalog.btrim(entry ->> 'option_a') = ''
       OR entry ->> 'option_b' IS NULL OR pg_catalog.btrim(entry ->> 'option_b') = ''
       OR entry ->> 'option_c' IS NULL OR pg_catalog.btrim(entry ->> 'option_c') = ''
       OR entry ->> 'option_d' IS NULL OR pg_catalog.btrim(entry ->> 'option_d') = ''
       OR pg_catalog.upper(entry ->> 'correct_option') NOT IN ('A','B','C','D')
  ) THEN
    RAISE EXCEPTION 'One or more imported questions are invalid' USING errcode = '22023';
  END IF;

  WITH input_rows AS (
    SELECT
      (entry ->> 'id')::uuid AS id,
      entry ->> 'question_text' AS question_text,
      entry ->> 'option_a' AS option_a,
      entry ->> 'option_b' AS option_b,
      entry ->> 'option_c' AS option_c,
      entry ->> 'option_d' AS option_d,
      pg_catalog.upper(entry ->> 'correct_option') AS correct_option
    FROM pg_catalog.jsonb_array_elements(p_rows) AS entry
  ),
  inserted_questions AS (
    INSERT INTO public.questions (
      id, subject_id, question_text, option_a, option_b, option_c, option_d, is_published
    )
    SELECT
      id, p_subject_id, question_text, option_a, option_b, option_c, option_d, true
    FROM input_rows
    RETURNING id
  )
  INSERT INTO public.question_answers(question_id, correct_option)
  SELECT i.id, r.correct_option
  FROM inserted_questions i
  JOIN input_rows r ON r.id = i.id;

  GET DIAGNOSTICS v_count = ROW_COUNT;
  RETURN v_count;
END;
$$;

REVOKE ALL ON FUNCTION public.import_questions_with_answers(uuid,jsonb)
FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.import_questions_with_answers(uuid,jsonb)
TO authenticated;