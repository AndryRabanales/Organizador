DO $$ 
BEGIN
    -- 1. Eliminar la restricción antigua atada a la ranura (slot_index) si existe
    ALTER TABLE public.schedule_entries DROP CONSTRAINT IF EXISTS schedule_entries_user_id_day_index_slot_index_key;
    
    -- 2. Renombrar la columna vieja a nuestro nuevo medidor de minutos absolutos SOLO SI existe
    IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_name='schedule_entries' AND column_name='slot_index') THEN
        ALTER TABLE public.schedule_entries RENAME COLUMN slot_index TO start_minute;
    END IF;

    -- 3. Añadir el medidor de duración de las etiquetas SOLO SI NO existe
    IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_name='schedule_entries' AND column_name='duration_minutes') THEN
        ALTER TABLE public.schedule_entries ADD COLUMN duration_minutes integer DEFAULT 30 NOT NULL;
    END IF;
    
    -- 4. Establecer la nueva restricción que impone la precisión sobre estos minutos
    ALTER TABLE public.schedule_entries DROP CONSTRAINT IF EXISTS schedule_entries_user_id_day_index_start_minute_key;
    ALTER TABLE public.schedule_entries ADD CONSTRAINT schedule_entries_user_id_day_index_start_minute_key UNIQUE (user_id, day_index, start_minute);

END $$;

-- ---------------------------------------------------------------------------
-- replace_schedule: atomic replacement of a user's schedule (and optionally notes).
-- The app calls this instead of DELETE + INSERT so a failed save can never leave
-- the schedule empty. Runs as the caller (RLS applies).
create or replace function public.replace_schedule(
  blocks jsonb,
  notes jsonb default null,
  delete_note_keys text[] default '{}'
)
returns void
language plpgsql
security invoker
set search_path = public
as $$
declare
  uid uuid := auth.uid();
begin
  if uid is null then
    raise exception 'not authenticated' using errcode = '28000';
  end if;

  delete from public.schedule_entries where user_id = uid;
  insert into public.schedule_entries (user_id, day_index, start_minute, duration_minutes, label_id)
  select uid,
         (b->>'day_index')::int,
         (b->>'start_minute')::int,
         (b->>'duration_minutes')::int,
         b->>'label_id'
  from jsonb_array_elements(coalesce(blocks, '[]'::jsonb)) as b;

  if notes is not null then
    -- Full replace of the notes too (used when restoring a local draft).
    delete from public.instance_notes where user_id = uid;
    insert into public.instance_notes (user_id, key, content)
    select uid, n.key, n.value from jsonb_each_text(notes) as n;
  elsif coalesce(array_length(delete_note_keys, 1), 0) > 0 then
    delete from public.instance_notes where user_id = uid and key = any(delete_note_keys);
  end if;
end;
$$;

revoke all on function public.replace_schedule(jsonb, jsonb, text[]) from public;
grant execute on function public.replace_schedule(jsonb, jsonb, text[]) to authenticated;

-- ---------------------------------------------------------------------------
-- MULTIPLE SCHEDULES
-- A user can have extra schedules ("organizadoras") besides the main one, e.g. another
-- person's week. The main schedule stays implicit: rows with schedule_id NULL.
-- All schedules share the user's labels and the hour range in calendar_config.
create table if not exists public.schedules (
  id uuid primary key default uuid_generate_v4(),
  user_id uuid not null references auth.users(id) on delete cascade,
  name text not null,
  created_at timestamp with time zone not null default timezone('utc'::text, now())
);

create index if not exists schedules_user_id_idx on public.schedules(user_id);

alter table public.schedules enable row level security;

create policy "Users can view their own schedules" on public.schedules
  for select using ((select auth.uid()) = user_id);
create policy "Users can insert their own schedules" on public.schedules
  for insert with check ((select auth.uid()) = user_id);
create policy "Users can update their own schedules" on public.schedules
  for update using ((select auth.uid()) = user_id);
create policy "Users can delete their own schedules" on public.schedules
  for delete using ((select auth.uid()) = user_id);

-- Display name of the main schedule (NULL = app default)
alter table public.calendar_config add column if not exists main_schedule_name text;

-- Blocks belong to a schedule (NULL = main)
alter table public.schedule_entries
  add column if not exists schedule_id uuid references public.schedules(id) on delete cascade;
create index if not exists schedule_entries_schedule_id_idx on public.schedule_entries(schedule_id);

-- Two schedules may have a block at the same time: uniqueness is per schedule.
alter table public.schedule_entries drop constraint if exists schedule_entries_user_id_day_index_start_minute_key;
create unique index if not exists schedule_entries_slot_key on public.schedule_entries
  (user_id, coalesce(schedule_id, '00000000-0000-0000-0000-000000000000'::uuid), day_index, start_minute);

-- Atomic replacement of ONE schedule's blocks (and optionally its notes).
-- Notes of an extra schedule live in instance_notes with the key prefixed by "<schedule_id>:".
create or replace function public.save_schedule(
  p_schedule_id uuid,
  blocks jsonb,
  notes jsonb default null,
  delete_note_keys text[] default '{}'
)
returns void
language plpgsql
security invoker
set search_path = public
as $$
declare
  uid uuid := auth.uid();
  prefix text := case when p_schedule_id is null then '' else p_schedule_id::text || ':' end;
begin
  if uid is null then
    raise exception 'not authenticated' using errcode = '28000';
  end if;
  if p_schedule_id is not null and not exists (
    select 1 from public.schedules where id = p_schedule_id and user_id = uid
  ) then
    raise exception 'schedule not found' using errcode = 'P0002';
  end if;

  delete from public.schedule_entries
   where user_id = uid and schedule_id is not distinct from p_schedule_id;

  insert into public.schedule_entries (user_id, schedule_id, day_index, start_minute, duration_minutes, label_id)
  select uid,
         p_schedule_id,
         (b->>'day_index')::int,
         (b->>'start_minute')::int,
         (b->>'duration_minutes')::int,
         b->>'label_id'
  from jsonb_array_elements(coalesce(blocks, '[]'::jsonb)) as b;

  if notes is not null then
    delete from public.instance_notes
     where user_id = uid
       and case when p_schedule_id is null then position(':' in key) = 0 else left(key, length(prefix)) = prefix end;
    insert into public.instance_notes (user_id, key, content)
    select uid, prefix || n.key, n.value from jsonb_each_text(notes) as n;
  elsif coalesce(array_length(delete_note_keys, 1), 0) > 0 then
    delete from public.instance_notes
     where user_id = uid
       and key in (select prefix || k from unnest(delete_note_keys) as k);
  end if;
end;
$$;

revoke all on function public.save_schedule(uuid, jsonb, jsonb, text[]) from public;
grant execute on function public.save_schedule(uuid, jsonb, jsonb, text[]) to authenticated;

-- App versions from before multiple schedules call replace_schedule and would mix every
-- schedule into one. Their saves are refused once an extra schedule exists; otherwise they
-- only ever touch the main schedule. (This supersedes the replace_schedule defined above.)
create or replace function public.replace_schedule(
  blocks jsonb,
  notes jsonb default null,
  delete_note_keys text[] default '{}'
)
returns void
language plpgsql
security invoker
set search_path = public
as $$
declare
  uid uuid := auth.uid();
begin
  if uid is null then
    raise exception 'not authenticated' using errcode = '28000';
  end if;
  if exists (select 1 from public.schedules where user_id = uid) then
    raise exception 'Esta version de la app esta desactualizada. Recarga la pagina para seguir guardando.';
  end if;
  perform public.save_schedule(null, blocks, notes, delete_note_keys);
end;
$$;

alter publication supabase_realtime add table public.schedules;
