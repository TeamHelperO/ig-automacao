-- =========================================================
-- v4 — Automação por anúncio de origem
-- Comentários em anúncios chegam no webhook com media.ad_id
-- (e às vezes media.ad_title); conversas iniciadas por anúncio
-- de clique pro Direct chegam com referral.ad_id.
-- =========================================================

-- Filtro por anúncio na automação
alter table automations
  add column if not exists target_ad_ids text[] not null default '{}',
  add column if not exists comment_source text not null default 'any';

alter table automations drop constraint if exists automations_comment_source_check;
alter table automations
  add constraint automations_comment_source_check
  check (comment_source in ('any', 'organic', 'ad'));

-- De qual anúncio o contato veio (primeiro anúncio que trouxe ele)
alter table contacts
  add column if not exists source_ad_id text,
  add column if not exists source_ad_title text,
  add column if not exists source_ad_at timestamptz;

create index if not exists contacts_source_ad_idx on contacts (account_id, source_ad_id);

-- Anúncios que já apareceram numa conta (comentários + conversas vindas de anúncio),
-- pra mostrar como opção no construtor de automação
drop function if exists ads_seen(uuid);
create function ads_seen(p_account_id uuid)
returns table (ad_id text, ad_title text, media_id text, events_count bigint, last_seen timestamptz)
language sql
stable
security definer
set search_path = public
as $$
  with src as (
    select
      raw->'media'->>'ad_id' as ad_id,
      raw->'media'->>'ad_title' as ad_title,
      coalesce(raw->'media'->>'original_media_id', raw->'media'->>'id') as media_id,
      received_at
    from events
    where account_id = p_account_id
      and event_type = 'comment'
      and raw->'media'->>'ad_id' is not null
    union all
    select
      coalesce(raw->'referral'->>'ad_id', raw->'message'->'referral'->>'ad_id'),
      coalesce(
        raw->'referral'->'ads_context_data'->>'ad_title',
        raw->'message'->'referral'->'ads_context_data'->>'ad_title'
      ),
      coalesce(
        raw->'referral'->'ads_context_data'->>'post_id',
        raw->'message'->'referral'->'ads_context_data'->>'post_id'
      ),
      received_at
    from events
    where account_id = p_account_id
      and event_type in ('message', 'story_reply')
      and coalesce(raw->'referral'->>'ad_id', raw->'message'->'referral'->>'ad_id') is not null
  )
  select
    ad_id,
    max(ad_title) as ad_title,
    max(media_id) as media_id,
    count(*) as events_count,
    max(received_at) as last_seen
  from src
  group by ad_id
  order by max(received_at) desc
  limit 100;
$$;

revoke all on function ads_seen(uuid) from public, anon, authenticated;
grant execute on function ads_seen(uuid) to service_role;
