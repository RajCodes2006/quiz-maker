-- Phase 3 admin management and duplicate-safe imports.

CREATE OR REPLACE FUNCTION private.normalize_question_prompt(p_prompt text)
RETURNS text LANGUAGE sql IMMUTABLE SET search_path = ''
AS $$
 SELECT pg_catalog.lower(pg_catalog.regexp_replace(pg_catalog.btrim(pg_catalog.normalize(p_prompt,NFKC)),'[[:space:][:punct:]]+',' ','g'));
$$;
REVOKE ALL ON FUNCTION private.normalize_question_prompt(text) FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION public.admin_list_questions(p_subject_id uuid DEFAULT NULL,p_limit integer DEFAULT 50,p_offset integer DEFAULT 0)
RETURNS TABLE(id uuid,subject_id uuid,subject_name text,question_text text,option_a text,option_b text,option_c text,option_d text,correct_option text,is_published boolean,created_at timestamptz)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = ''
AS $$
BEGIN
 IF auth.uid() IS NULL OR NOT private.is_admin() THEN RAISE EXCEPTION 'Admin access required' USING errcode='42501'; END IF;
 IF p_limit IS NULL OR p_limit<1 OR p_limit>100 OR p_offset IS NULL OR p_offset<0 THEN RAISE EXCEPTION 'Invalid pagination parameters' USING errcode='22023'; END IF;
 RETURN QUERY SELECT q.id,q.subject_id,s.name::text,q.question_text,q.option_a,q.option_b,q.option_c,q.option_d,a.correct_option,q.is_published,q.created_at
 FROM public.questions q JOIN public.subjects s ON s.id=q.subject_id JOIN public.question_answers a ON a.question_id=q.id
 WHERE p_subject_id IS NULL OR q.subject_id=p_subject_id ORDER BY q.created_at DESC,q.id LIMIT p_limit OFFSET p_offset;
END;
$$;
REVOKE ALL ON FUNCTION public.admin_list_questions(uuid,integer,integer) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.admin_list_questions(uuid,integer,integer) TO authenticated;

CREATE OR REPLACE FUNCTION public.admin_update_question_with_answer(p_question_id uuid,p_question_text text,p_option_a text,p_option_b text,p_option_c text,p_option_d text,p_correct_option text,p_is_published boolean)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
BEGIN
 IF auth.uid() IS NULL OR NOT private.is_admin() THEN RAISE EXCEPTION 'Admin access required' USING errcode='42501'; END IF;
 IF p_question_id IS NULL OR p_question_text IS NULL OR pg_catalog.length(pg_catalog.btrim(p_question_text))<5
 OR p_option_a IS NULL OR pg_catalog.btrim(p_option_a)='' OR p_option_b IS NULL OR pg_catalog.btrim(p_option_b)=''
 OR p_option_c IS NULL OR pg_catalog.btrim(p_option_c)='' OR p_option_d IS NULL OR pg_catalog.btrim(p_option_d)=''
 OR p_correct_option NOT IN ('A','B','C','D') OR p_is_published IS NULL THEN RAISE EXCEPTION 'Invalid question data' USING errcode='22023'; END IF;
 UPDATE public.questions SET question_text=p_question_text,option_a=p_option_a,option_b=p_option_b,option_c=p_option_c,option_d=p_option_d,is_published=p_is_published WHERE id=p_question_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Question not found' USING errcode='P0002'; END IF;
 INSERT INTO public.question_answers(question_id,correct_option,updated_at) VALUES(p_question_id,p_correct_option,pg_catalog.now())
 ON CONFLICT(question_id) DO UPDATE SET correct_option=EXCLUDED.correct_option,updated_at=EXCLUDED.updated_at;
END;
$$;
REVOKE ALL ON FUNCTION public.admin_update_question_with_answer(uuid,text,text,text,text,text,text,boolean) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.admin_update_question_with_answer(uuid,text,text,text,text,text,text,boolean) TO authenticated;

CREATE OR REPLACE FUNCTION public.admin_delete_question(p_question_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
BEGIN
 IF auth.uid() IS NULL OR NOT private.is_admin() THEN RAISE EXCEPTION 'Admin access required' USING errcode='42501'; END IF;
 IF EXISTS(SELECT 1 FROM public.quiz_responses WHERE question_id=p_question_id) THEN RAISE EXCEPTION 'Question has quiz history; unpublish it instead' USING errcode='23503'; END IF;
 DELETE FROM public.questions WHERE id=p_question_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Question not found' USING errcode='P0002'; END IF;
END;
$$;
REVOKE ALL ON FUNCTION public.admin_delete_question(uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.admin_delete_question(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.admin_update_subject(p_subject_id uuid,p_name text,p_slug text,p_description text,p_is_active boolean)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
BEGIN
 IF auth.uid() IS NULL OR NOT private.is_admin() THEN RAISE EXCEPTION 'Admin access required' USING errcode='42501'; END IF;
 IF p_subject_id IS NULL OR p_name IS NULL OR pg_catalog.length(pg_catalog.btrim(p_name))<2 OR p_slug IS NULL OR p_slug !~ '^[a-z0-9]+(-[a-z0-9]+)*$' OR p_description IS NULL OR p_is_active IS NULL THEN
 RAISE EXCEPTION 'Invalid subject data' USING errcode='22023'; END IF;
 UPDATE public.subjects SET name=pg_catalog.btrim(p_name),slug=p_slug,description=p_description,is_active=p_is_active WHERE id=p_subject_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Subject not found' USING errcode='P0002'; END IF;
END;
$$;
REVOKE ALL ON FUNCTION public.admin_update_subject(uuid,text,text,text,boolean) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.admin_update_subject(uuid,text,text,text,boolean) TO authenticated;

CREATE OR REPLACE FUNCTION public.admin_delete_subject(p_subject_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
BEGIN
 IF auth.uid() IS NULL OR NOT private.is_admin() THEN RAISE EXCEPTION 'Admin access required' USING errcode='42501'; END IF;
 IF EXISTS(SELECT 1 FROM public.quiz_attempts WHERE subject_id=p_subject_id) THEN RAISE EXCEPTION 'Subject has saved quiz history; deactivate it instead' USING errcode='23503'; END IF;
 DELETE FROM public.subjects WHERE id=p_subject_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Subject not found' USING errcode='P0002'; END IF;
END;
$$;
REVOKE ALL ON FUNCTION public.admin_delete_subject(uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.admin_delete_subject(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.import_questions_with_answers_report(p_subject_id uuid,p_rows jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE v_row jsonb;v_id uuid;v_prompt text;v_seen_prompts text[]:=ARRAY[]::text[];v_inserted integer:=0;v_skipped integer:=0;
BEGIN
 IF auth.uid() IS NULL OR NOT private.is_admin() THEN RAISE EXCEPTION 'Admin access required' USING errcode='42501'; END IF;
 IF p_subject_id IS NULL OR p_rows IS NULL OR pg_catalog.jsonb_typeof(p_rows)<>'array' OR pg_catalog.jsonb_array_length(p_rows)<1 OR pg_catalog.jsonb_array_length(p_rows)>500 THEN RAISE EXCEPTION 'Invalid import payload' USING errcode='22023'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.subjects WHERE id=p_subject_id) THEN RAISE EXCEPTION 'Subject not found' USING errcode='P0002'; END IF;
 PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_subject_id::text,1));
 FOR v_row IN SELECT value FROM pg_catalog.jsonb_array_elements(p_rows) AS source_rows(value) LOOP
  IF v_row->>'id' IS NULL OR v_row->>'question_text' IS NULL OR pg_catalog.length(pg_catalog.btrim(v_row->>'question_text'))<5
  OR v_row->>'option_a' IS NULL OR pg_catalog.btrim(v_row->>'option_a')='' OR v_row->>'option_b' IS NULL OR pg_catalog.btrim(v_row->>'option_b')=''
  OR v_row->>'option_c' IS NULL OR pg_catalog.btrim(v_row->>'option_c')='' OR v_row->>'option_d' IS NULL OR pg_catalog.btrim(v_row->>'option_d')=''
  OR pg_catalog.upper(v_row->>'correct_option') NOT IN ('A','B','C','D') THEN RAISE EXCEPTION 'One or more imported questions are invalid' USING errcode='22023'; END IF;
  v_prompt:=private.normalize_question_prompt(v_row->>'question_text');
  IF v_prompt=ANY(v_seen_prompts) OR EXISTS(SELECT 1 FROM public.questions q WHERE q.subject_id=p_subject_id AND private.normalize_question_prompt(q.question_text)=v_prompt) THEN
   v_skipped:=v_skipped+1;v_seen_prompts:=pg_catalog.array_append(v_seen_prompts,v_prompt);CONTINUE;
  END IF;
  v_id:=(v_row->>'id')::uuid;
  INSERT INTO public.questions(id,subject_id,question_text,option_a,option_b,option_c,option_d,is_published)
  VALUES(v_id,p_subject_id,v_row->>'question_text',v_row->>'option_a',v_row->>'option_b',v_row->>'option_c',v_row->>'option_d',true);
  INSERT INTO public.question_answers(question_id,correct_option) VALUES(v_id,pg_catalog.upper(v_row->>'correct_option'));
  v_seen_prompts:=pg_catalog.array_append(v_seen_prompts,v_prompt);v_inserted:=v_inserted+1;
 END LOOP;
 RETURN pg_catalog.jsonb_build_object('insertedCount',v_inserted,'skippedCount',v_skipped);
END;
$$;
REVOKE ALL ON FUNCTION public.import_questions_with_answers_report(uuid,jsonb) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.import_questions_with_answers_report(uuid,jsonb) TO authenticated;

