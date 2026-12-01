-- CU Quiz Platform: Supabase database schema
-- Run this file in the Supabase SQL Editor.

create extension if not exists pgcrypto;

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text not null default '' CONSTRAINT profiles_full_name_length_check CHECK (char_length(full_name) <= 120),
  role text not null default 'student' check (role in ('student', 'admin')),
  created_at timestamptz not null default now()
);

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_constraint
    WHERE conrelid = 'public.profiles'::regclass
      AND conname = 'profiles_full_name_length_check'
  ) THEN
    ALTER TABLE public.profiles
      ADD CONSTRAINT profiles_full_name_length_check CHECK (char_length(full_name) <= 120);
  END IF;
END;
$$;

create table if not exists public.subjects (
  id uuid primary key default gen_random_uuid(),
  name text not null unique,
  slug text not null unique,
  description text not null default '',
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists public.questions (
  id uuid primary key default gen_random_uuid(),
  subject_id uuid not null references public.subjects(id) on delete cascade,
  question_text text not null,
  option_a text not null,
  option_b text not null,
  option_c text not null,
  option_d text not null,
  is_published boolean not null default true,
  created_at timestamptz not null default now()
);

-- Correct answers are deliberately stored separately from student-readable questions.
create table if not exists public.question_answers (
  question_id uuid primary key references public.questions(id) on delete cascade,
  correct_option text not null check (correct_option in ('A', 'B', 'C', 'D')),
  updated_at timestamptz not null default now()
);

create table if not exists public.quiz_attempts (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  subject_id uuid not null references public.subjects(id),
  total_questions integer not null check (total_questions > 0),
  correct_count integer not null check (correct_count >= 0 and correct_count <= total_questions),
  score integer not null default 0,
  completed_at timestamptz not null default now()
);

create table if not exists public.quiz_responses (
  id uuid primary key default gen_random_uuid(),
  attempt_id uuid not null references public.quiz_attempts(id) on delete cascade,
  question_id uuid not null references public.questions(id),
  selected_option text check (selected_option in ('A', 'B', 'C', 'D')),
  selected_option_text text,
  question_index integer not null default 0 check (question_index >= 0),
  is_correct boolean not null default false,
  unique (attempt_id, question_id)
);

alter table public.quiz_responses
  add column if not exists selected_option_text text;
alter table public.quiz_responses
  add column if not exists question_index integer not null default 0 check (question_index >= 0);

create index if not exists questions_subject_published_idx
  on public.questions(subject_id, is_published);
create index if not exists attempts_user_completed_idx
  on public.quiz_attempts(user_id, completed_at desc);
create index if not exists responses_attempt_idx
  on public.quiz_responses(attempt_id);
create index if not exists responses_attempt_order_idx
  on public.quiz_responses(attempt_id, question_index);

-- A non-exposed helper schema avoids recursive profile RLS policies.
create schema if not exists private;
revoke all on schema private from public;
grant usage on schema private to authenticated;

create or replace function private.is_admin()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.profiles
    where id = (select auth.uid())
      and role = 'admin'
  );
$$;

revoke all on function private.is_admin() from public;
grant execute on function private.is_admin() to authenticated;

-- Create a student profile for every new Auth user. Role is never taken from user metadata.
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (id, full_name, role)
  values (
    new.id,
    coalesce(new.raw_user_meta_data ->> 'full_name', ''),
    'student'
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute procedure public.handle_new_user();

alter table public.profiles enable row level security;
alter table public.subjects enable row level security;
alter table public.questions enable row level security;
alter table public.question_answers enable row level security;
alter table public.quiz_attempts enable row level security;
alter table public.quiz_responses enable row level security;

-- Explicit grants are required for access through the Supabase Data API.
grant select on public.profiles to authenticated;
grant update (full_name) on public.profiles to authenticated;

grant select, insert, update, delete on public.subjects to authenticated;
grant insert on public.questions to authenticated;
grant insert on public.question_answers to authenticated;
grant select on public.quiz_attempts to authenticated;
grant select on public.quiz_responses to authenticated;

-- Profiles: users can read their own profile; admins can read all profiles.
drop policy if exists "Profiles are readable by owner or admin" on public.profiles;
create policy "Profiles are readable by owner or admin"
  on public.profiles for select to authenticated
  using ((select auth.uid()) = id or (select private.is_admin()));

drop policy if exists "Users can update their own name" on public.profiles;
create policy "Users can update their own name"
  on public.profiles for update to authenticated
  using ((select auth.uid()) = id)
  with check ((select auth.uid()) = id);

-- Subjects: students see active subjects; admins manage all subjects.
drop policy if exists "Active subjects are readable" on public.subjects;
create policy "Active subjects are readable"
  on public.subjects for select to authenticated
  using (is_active or (select private.is_admin()));

drop policy if exists "Admins manage subjects" on public.subjects;
create policy "Admins manage subjects"
  on public.subjects for all to authenticated
  using ((select private.is_admin()))
  with check ((select private.is_admin()));

-- Questions: students see published questions; admins manage all questions.
-- Questions are delivered through server-issued quiz sessions, not direct student reads.
drop policy if exists "Published questions are readable" on public.questions;
drop policy if exists "Admins manage questions" on public.questions;
drop policy if exists "Admins insert questions" on public.questions;
create policy "Admins insert questions"
  on public.questions for insert to authenticated
  with check ((select private.is_admin()));

-- Only admins can access answer keys. Student scoring runs in a server-only API route.
-- Answer keys remain server-only; admins can add them through the insert RPC.
drop policy if exists "Admins manage answer keys" on public.question_answers;
drop policy if exists "Admins insert answer keys" on public.question_answers;
create policy "Admins insert answer keys"
  on public.question_answers for insert to authenticated
  with check ((select private.is_admin()));

-- Students can read only their own attempts and responses.
drop policy if exists "Users read own attempts" on public.quiz_attempts;
create policy "Users read own attempts"
  on public.quiz_attempts for select to authenticated
  using (user_id = (select auth.uid()) or (select private.is_admin()));

drop policy if exists "Users read own responses" on public.quiz_responses;
create policy "Users read own responses"
  on public.quiz_responses for select to authenticated
  using (
    exists (
      select 1 from public.quiz_attempts a
      where a.id = attempt_id
        and (a.user_id = (select auth.uid()) or (select private.is_admin()))
    )
  );

-- No client-side INSERT/UPDATE policies exist for attempts or responses.
-- The server route writes them after verifying the signed-in user.

-- To promote the first administrator, sign up normally, then run this as the project owner:
-- update public.profiles
-- set role = 'admin'
-- where id = (select id from auth.users where email = 'your-admin-email@example.com');


-- ---------------------------------------------------------------------------
-- Hardening: atomic question writes and single-use, server-issued quiz sessions
-- ---------------------------------------------------------------------------

create table if not exists public.quiz_sessions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  subject_id uuid not null references public.subjects(id) on delete cascade,
  question_ids uuid[] not null,
  question_count integer not null check (question_count in (10, 20, 40, 80)),
  answer_tokens jsonb not null,
  option_labels jsonb not null,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  submitted_at timestamptz
);

create index if not exists quiz_sessions_user_created_idx
  on public.quiz_sessions(user_id, created_at desc);
create index if not exists quiz_sessions_expires_idx
  on public.quiz_sessions(expires_at);

alter table public.quiz_sessions enable row level security;
revoke all on public.quiz_sessions from public, anon, authenticated;
grant select, insert, update, delete on public.quiz_sessions to service_role;
-- The session generator reads the same question pool used by student quiz pages.
grant select on public.subjects, public.questions, public.question_answers to service_role;
grant select, insert, delete on public.quiz_attempts to service_role;
grant select, insert on public.quiz_responses to service_role;

-- Single-question admin creation is a single transaction.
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

-- Quiz questions and option tokens are generated only on the server.
-- Correct tokens are stored in a server-only table, never returned to the client.
create or replace function public.create_quiz_session(
  p_user_id uuid,
  p_subject_id uuid,
  p_question_count integer
)
returns jsonb
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_hour_count integer;
  v_day_count integer;
  v_last_created timestamptz;
  v_session_id uuid;
  v_question_ids uuid[];
  v_questions jsonb;
  v_answer_tokens jsonb;
  v_option_labels jsonb;
  v_expires_at timestamptz;
begin
  if pg_catalog.random() < 0.02 then
    perform public.purge_quiz_sessions();
  end if;

  if p_user_id is null or p_subject_id is null
     or p_question_count not in (10,20,40,80) then
    raise exception 'Invalid quiz request' using errcode = '22023';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(p_user_id::text, 0)
  );

  select count(*) into v_hour_count
  from public.quiz_sessions
  where user_id = p_user_id and created_at > pg_catalog.now() - interval '1 hour';

  select count(*), max(created_at) into v_day_count, v_last_created
  from public.quiz_sessions
  where user_id = p_user_id and created_at > pg_catalog.now() - interval '24 hours';

  if v_hour_count >= 5 or v_day_count >= 15
     or (v_last_created is not null and v_last_created > pg_catalog.now() - interval '30 seconds') then
    raise exception 'Quiz start limit reached. Please wait before starting another quiz.'
      using errcode = 'P0001';
  end if;

  if not exists (
    select 1 from public.subjects
    where id = p_subject_id and is_active = true
  ) then
    raise exception 'Subject is inactive or unavailable' using errcode = 'P0001';
  end if;

  if (
    select count(*)
    from public.questions q
    join public.question_answers a on a.question_id = q.id
    where q.subject_id = p_subject_id and q.is_published = true
  ) < p_question_count then
    raise exception 'Not enough published questions with answer keys for this quiz size.'
      using errcode = 'P0001';
  end if;

  with picked as (
    select
      q.id, q.question_text,
      q.option_a, q.option_b, q.option_c, q.option_d,
      a.correct_option,
      pg_catalog.row_number() over (order by pg_catalog.random())::integer as question_order
    from public.questions q
    join public.question_answers a on a.question_id = q.id
    where q.subject_id = p_subject_id and q.is_published = true
    order by pg_catalog.random()
    limit p_question_count
  ),
  option_rows as (
    select
      p.id, p.question_text, p.question_order, p.correct_option,
      opt.source_key, opt.option_text,
      gen_random_uuid()::text as token,
      pg_catalog.row_number() over (
        partition by p.id order by pg_catalog.random()
      )::integer as option_position
    from picked p
    cross join lateral (
      values
        ('A'::text, p.option_a),
        ('B'::text, p.option_b),
        ('C'::text, p.option_c),
        ('D'::text, p.option_d)
    ) as opt(source_key, option_text)
  ),
  grouped as (
    select
      id, question_text, question_order,
      pg_catalog.jsonb_agg(
        pg_catalog.jsonb_build_object(
          'token', token,
          'label', case option_position
            when 1 then 'A' when 2 then 'B' when 3 then 'C' else 'D' end,
          'text', option_text
        ) order by option_position
      ) as options,
      pg_catalog.max(token) filter (where source_key = correct_option) as correct_token,
      pg_catalog.jsonb_object_agg(
        token,
        pg_catalog.jsonb_build_object(
          'label', case option_position
            when 1 then 'A' when 2 then 'B' when 3 then 'C' else 'D' end,
          'sourceKey', source_key,
          'text', option_text
        )
      ) as label_map
    from option_rows
    group by id, question_text, question_order
  )
  select
    pg_catalog.array_agg(id order by question_order),
    pg_catalog.jsonb_agg(
      pg_catalog.jsonb_build_object(
        'id', id,
        'question_text', question_text,
        'options', options
      ) order by question_order
    ),
    pg_catalog.jsonb_object_agg(id::text, correct_token),
    pg_catalog.jsonb_object_agg(id::text, label_map)
  into v_question_ids, v_questions, v_answer_tokens, v_option_labels
  from grouped;

  if v_question_ids is null or pg_catalog.cardinality(v_question_ids) <> p_question_count then
    raise exception 'Could not generate a complete quiz. Please retry.' using errcode = 'P0001';
  end if;

  insert into public.quiz_sessions (
    user_id, subject_id, question_ids, question_count,
    answer_tokens, option_labels, expires_at
  ) values (
    p_user_id, p_subject_id, v_question_ids, p_question_count,
    v_answer_tokens, v_option_labels, pg_catalog.now() + interval '2 hours'
  )
  returning id, expires_at into v_session_id, v_expires_at;

  return pg_catalog.jsonb_build_object(
    'sessionId', v_session_id,
    'expiresAt', v_expires_at,
    'questions', v_questions
  );
end;
$$;

revoke all on function public.create_quiz_session(uuid,uuid,integer) from public, anon, authenticated;
grant execute on function public.create_quiz_session(uuid,uuid,integer) to service_role;

-- A locked session can be submitted once, with exactly one valid option for every question.
create or replace function public.submit_quiz_session(
  p_user_id uuid,
  p_session_id uuid,
  p_answers jsonb
)
returns jsonb
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_session public.quiz_sessions%rowtype;
  v_question_id uuid;
  v_token text;
  v_correct_count integer := 0;
  v_attempt_id uuid;
  v_answer_count integer;
begin
  if p_user_id is null or p_session_id is null
     or p_answers is null or pg_catalog.jsonb_typeof(p_answers) <> 'object' then
    raise exception 'Invalid quiz submission' using errcode = '22023';
  end if;

  -- Serialize submissions for this student so concurrent quizzes cannot exceed the retention limit.
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(p_user_id::text, 0)
  );

  select * into v_session
  from public.quiz_sessions
  where id = p_session_id and user_id = p_user_id
  for update;

  if not found then
    raise exception 'Quiz session was not found' using errcode = 'P0001';
  end if;

  if v_session.submitted_at is not null then
    raise exception 'This quiz has already been submitted' using errcode = 'P0001';
  end if;

  if v_session.expires_at <= pg_catalog.now() then
    raise exception 'This quiz session has expired. Start a new quiz.' using errcode = 'P0001';
  end if;

  select count(*) into v_answer_count
  from pg_catalog.jsonb_object_keys(p_answers);

  if v_answer_count <> v_session.question_count then
    raise exception 'Answer every question before submitting' using errcode = '22023';
  end if;

  foreach v_question_id in array v_session.question_ids loop
    if not (p_answers ? v_question_id::text) then
      raise exception 'Answer every question before submitting' using errcode = '22023';
    end if;

    v_token := p_answers ->> v_question_id::text;
    if v_token is null
       or not ((v_session.option_labels -> v_question_id::text) ? v_token) then
      raise exception 'One or more selected options are invalid' using errcode = '22023';
    end if;

    if v_token = v_session.answer_tokens ->> v_question_id::text then
      v_correct_count := v_correct_count + 1;
    end if;
  end loop;

  insert into public.quiz_attempts (
    user_id, subject_id, total_questions, correct_count, score
  ) values (
    p_user_id, v_session.subject_id, v_session.question_count, v_correct_count, v_correct_count
  )
  returning id into v_attempt_id;

  insert into public.quiz_responses (
    attempt_id, question_id, selected_option, selected_option_text, question_index, is_correct
  )
  select
    v_attempt_id,
    q.question_id,
    v_session.option_labels -> q.question_id::text -> (p_answers ->> q.question_id::text) ->> 'label',
    v_session.option_labels -> q.question_id::text -> (p_answers ->> q.question_id::text) ->> 'text',
    (q.question_order - 1)::integer,
    (p_answers ->> q.question_id::text) = (v_session.answer_tokens ->> q.question_id::text)
  from unnest(v_session.question_ids) with ordinality as q(question_id, question_order);

  update public.quiz_sessions
  set submitted_at = pg_catalog.now()
  where id = v_session.id;

  -- Keep the new attempt plus the four most recent prior attempts, across all subjects.
  -- Deleting an attempt cascades to its saved question responses.
  with ranked_attempts as (
    select
      id,
      pg_catalog.row_number() over (
        order by (id = v_attempt_id) desc, completed_at desc, id desc
      ) as position
    from public.quiz_attempts
    where user_id = p_user_id
  )
  delete from public.quiz_attempts as old_attempt
  using ranked_attempts
  where old_attempt.id = ranked_attempts.id
    and ranked_attempts.position > 5;

  return pg_catalog.jsonb_build_object(
    'attemptId', v_attempt_id,
    'correctCount', v_correct_count,
    'totalQuestions', v_session.question_count
  );
end;
$$;

revoke all on function public.submit_quiz_session(uuid,uuid,jsonb) from public, anon, authenticated;
grant execute on function public.submit_quiz_session(uuid,uuid,jsonb) to service_role;



-- Safe authenticated reads: count, resume the caller's active quiz, or review their own attempt.
create or replace function public.get_available_question_count(p_subject_id uuid)
returns integer language plpgsql stable security definer set search_path = ''
as $$
declare v_count integer;
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode = '42501'; end if;
  select count(*)::integer into v_count
  from public.questions q
  join public.question_answers a on a.question_id = q.id
  where q.subject_id = p_subject_id and q.is_published = true
    and exists (select 1 from public.subjects s where s.id = p_subject_id and s.is_active = true);
  return coalesce(v_count, 0);
end;
$$;
revoke all on function public.get_available_question_count(uuid) from public, anon;
grant execute on function public.get_available_question_count(uuid) to authenticated;

create or replace function public.resume_quiz_session(p_subject_id uuid)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare v_session public.quiz_sessions%rowtype; v_questions jsonb;
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode = '42501'; end if;
  select * into v_session from public.quiz_sessions
  where user_id = auth.uid() and subject_id = p_subject_id
    and submitted_at is null and expires_at > pg_catalog.now()
  order by created_at desc limit 1;
  if not found then return null; end if;
  select pg_catalog.jsonb_agg(
    pg_catalog.jsonb_build_object(
      'id', q.id, 'question_text', q.question_text,
      'options', (
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'token', option_entry.key, 'label', option_entry.value ->> 'label',
          'text', option_entry.value ->> 'text'
        ) order by option_entry.value ->> 'label')
        from pg_catalog.jsonb_each(v_session.option_labels -> q.id::text) as option_entry(key, value)
      )
    ) order by picked.question_order
  ) into v_questions
  from unnest(v_session.question_ids) with ordinality as picked(question_id, question_order)
  join public.questions q on q.id = picked.question_id;
  return pg_catalog.jsonb_build_object(
    'sessionId', v_session.id, 'expiresAt', v_session.expires_at,
    'questions', coalesce(v_questions, '[]'::jsonb)
  );
end;
$$;
revoke all on function public.resume_quiz_session(uuid) from public, anon;
grant execute on function public.resume_quiz_session(uuid) to authenticated;

create or replace function public.get_quiz_attempt_review(p_attempt_id uuid)
returns jsonb language plpgsql stable security definer set search_path = ''
as $$
declare v_review jsonb;
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode = '42501'; end if;
  if not exists (
    select 1 from public.quiz_attempts a
    where a.id = p_attempt_id and (a.user_id = auth.uid() or private.is_admin())
  ) then raise exception 'Attempt not found' using errcode = 'P0002'; end if;
  select coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
    'id', q.id, 'question_text', q.question_text,
    'question_index', r.question_index, 'is_correct', r.is_correct,
    'selected_option', r.selected_option, 'selected_option_text', r.selected_option_text,
    'correct_answer', case a.correct_option
      when 'A' then q.option_a when 'B' then q.option_b
      when 'C' then q.option_c when 'D' then q.option_d else null end
  ) order by r.question_index), '[]'::jsonb)
  into v_review
  from public.quiz_responses r
  join public.questions q on q.id = r.question_id
  left join public.question_answers a on a.question_id = q.id
  where r.attempt_id = p_attempt_id;
  return v_review;
end;
$$;
revoke all on function public.get_quiz_attempt_review(uuid) from public, anon;
grant execute on function public.get_quiz_attempt_review(uuid) to authenticated;

create or replace function public.purge_quiz_sessions()
returns integer language plpgsql security definer set search_path = ''
as $$
declare v_deleted integer;
begin
  delete from public.quiz_sessions
  where expires_at <= pg_catalog.now()
     or submitted_at <= pg_catalog.now() - interval '1 day';
  get diagnostics v_deleted = row_count;
  return v_deleted;
end;
$$;
revoke all on function public.purge_quiz_sessions() from public, anon, authenticated;
grant execute on function public.purge_quiz_sessions() to service_role;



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
