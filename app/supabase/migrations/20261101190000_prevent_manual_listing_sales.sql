create or replace function public.guard_listing_moderation_and_reservation()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if coalesce(auth.role(), '') <> 'service_role'
    and current_user not in ('postgres', 'supabase_admin') then
    if new.removed_at is distinct from old.removed_at then
      raise exception 'Only an administrator can moderate a listing'
        using errcode = '42501';
    end if;

    if new.status = 'Reserved'
      or (new.status = 'Sold' and old.status is distinct from 'Sold')
      or (old.status in ('Reserved', 'Sold') and new.status is distinct from old.status) then
      raise exception 'Listing reservations and completed sales cannot be changed directly'
        using errcode = '42501';
    end if;
  end if;

  return new;
end;
$$;

drop trigger if exists listings_guard_moderation_and_reservation on public.listings;
create trigger listings_guard_moderation_and_reservation
  before update of status, removed_at on public.listings
  for each row
  execute function public.guard_listing_moderation_and_reservation();
