INSERT INTO auth.users(id,email,raw_user_meta_data)
VALUES
 ('00000000-0000-4000-8000-000000000001','student@ci.invalid','{"full_name":"CI Student"}'::jsonb),
 ('00000000-0000-4000-8000-000000000002','admin@ci.invalid','{"full_name":"CI Admin"}'::jsonb);
UPDATE public.profiles SET role='admin' WHERE id='00000000-0000-4000-8000-000000000002';
INSERT INTO public.subjects(id,name,slug,description,is_active)
VALUES('00000000-0000-4000-8000-000000000010','CI Smoke Subject','ci-smoke-subject','Database smoke-test fixture',true);
DO $$
DECLARE qid uuid; i integer;
BEGIN
  FOR i IN 1..100 LOOP
    INSERT INTO public.questions(subject_id,question_text,option_a,option_b,option_c,option_d,is_published)
    VALUES('00000000-0000-4000-8000-000000000010','CI test question '||i,'Option A','Option B','Option C','Option D',true)
    RETURNING id INTO qid;
    INSERT INTO public.question_answers(question_id,correct_option)
    VALUES(qid,CASE WHEN i%4=0 THEN 'D' WHEN i%4=1 THEN 'A' WHEN i%4=2 THEN 'B' ELSE 'C' END);
  END LOOP;
END;
$$;
