-- Misafir temizligi aboneligi olan misafiri silmez.
--
-- App Store 5.1.1(v): satin almak icin hesap istenmez. Hesabi olmayan kisi
-- sessizce acilan misafir oturumuyla satin alir; abonelik satiri o misafire
-- baglanir. Gunluk temizlik 30 gundur oturum acmamis misafiri silerse satir
-- da (on delete cascade) gider ve kisi parasini odedigi Premium'u kaybeder.
-- Misafirin oturumu yenilenirken last_sign_in_at degismedigi icin bu her
-- misafir abonede bir ay sonra olurdu.
--
-- Bitisinin uzerinden 30 gun gecmis abonelik misafiri korumaz; aksi halde
-- vazgecilmis her misafir sonsuza kadar kalirdi.
--
-- Canli tanim 2026-12-22'de okundu, depodaki 202609290001 ile ayniydi; tek
-- fark asagidaki "subscriptions" kosulu.

create or replace function public.purge_stale_anonymous_users()
returns integer
language plpgsql
security definer
set search_path = public, pg_temp, auth
as $$
declare
  removed integer;
begin
  with doomed as (
    delete from auth.users
    where is_anonymous
      and coalesce(last_sign_in_at, created_at) < now() - interval '30 days'
      and not exists (
        select 1 from public.table_members
        where table_members.user_id = users.id
      )
      and not exists (
        select 1 from public.cloud_tables
        where cloud_tables.owner_id = users.id
      )
      and not exists (
        select 1 from public.subscriptions
        where subscriptions.user_id = users.id
          and subscriptions.expires_at > now() - interval '30 days'
      )
    returning 1
  )
  select count(*) into removed from doomed;
  return removed;
end;
$$;

revoke all on function public.purge_stale_anonymous_users() from public, anon, authenticated;

-- Sonuc: yeni tanimda abonelik kosulu var mi.
select position('public.subscriptions' in pg_get_functiondef(
  'public.purge_stale_anonymous_users()'::regprocedure
)) > 0 as abonelik_korunuyor;
