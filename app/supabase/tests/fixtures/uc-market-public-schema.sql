


SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;


CREATE SCHEMA IF NOT EXISTS "public";


ALTER SCHEMA "public" OWNER TO "pg_database_owner";


COMMENT ON SCHEMA "public" IS 'standard public schema';



CREATE OR REPLACE FUNCTION "public"."admin_remove_listing"("p_listing_id" bigint) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
begin
  if not exists (
    select 1
    from public.profiles p
    where p.id = auth.uid()
      and p.role = 'admin'
  ) then
    raise exception 'Only administrators can moderate listings'
      using errcode = '42501';
  end if;

  update public.listings
    set removed_at = coalesce(removed_at, now())
    where id = p_listing_id;

  if not found then
    raise exception 'Listing not found'
      using errcode = 'P0002';
  end if;
end;
$$;


ALTER FUNCTION "public"."admin_remove_listing"("p_listing_id" bigint) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."begin_cash_purchase"("p_purchase_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  target_listing_id bigint;
begin
  select p.listing_id
    into target_listing_id
    from public.purchases p
    where p.id = p_purchase_id
      and p.buyer_id = auth.uid();

  if not found then
    raise exception 'This accepted purchase cannot be changed to cash'
      using errcode = '23514';
  end if;

  perform 1
    from public.listings l
    where l.id = target_listing_id
    for update;

  select p.listing_id
    into target_listing_id
    from public.purchases p
    where p.id = p_purchase_id
      and p.buyer_id = auth.uid()
      and p.status = 'accepted'
      and p.payment_method = 'online'
      and p.stripe_checkout_session_id is null
      and not p.stripe_checkout_creating
    for update;

  if not found or not exists (
    select 1
    from public.listings l
    where l.id = target_listing_id
      and l.status = 'Reserved'
  ) then
    raise exception 'The listing is no longer reserved for this purchase'
      using errcode = '23514';
  end if;

  update public.purchases
    set status = 'cash_pending',
        payment_method = 'cash'
    where id = p_purchase_id;
end;
$$;


ALTER FUNCTION "public"."begin_cash_purchase"("p_purchase_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."cancel_purchase_request"("p_purchase_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
begin
  update public.purchases
    set status = 'cancelled'
    where id = p_purchase_id
      and buyer_id = auth.uid()
      and status = 'pending';

  if not found then
    raise exception 'Only a pending request can be cancelled'
      using errcode = '23514';
  end if;
end;
$$;


ALTER FUNCTION "public"."cancel_purchase_request"("p_purchase_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."claim_purchase_checkout"("p_purchase_id" "uuid", "p_buyer_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  target public.purchases%rowtype;
  target_listing_id bigint;
  listing_status text;
begin
  select p.listing_id
    into target_listing_id
    from public.purchases p
    where p.id = p_purchase_id
      and p.buyer_id = p_buyer_id;

  if not found then
    raise exception 'Purchase request not found'
      using errcode = 'P0002';
  end if;

  perform 1
    from public.listings l
    where l.id = target_listing_id
    for update;

  select *
    into target
    from public.purchases p
    where p.id = p_purchase_id
      and p.buyer_id = p_buyer_id
    for update;

  if not found
    or target.status <> 'accepted'
    or target.payment_method <> 'online' then
    raise exception 'Purchase is not available for online payment'
      using errcode = '23514';
  end if;

  select l.status
    into listing_status
    from public.listings l
    where l.id = target.listing_id;

  if listing_status is distinct from 'Reserved' then
    raise exception 'Listing is no longer reserved for this purchase'
      using errcode = '23514';
  end if;

  if target.stripe_checkout_session_id is not null then
    return jsonb_build_object(
      'attempt', target.stripe_checkout_attempt,
      'session_id', target.stripe_checkout_session_id,
      'create', false,
      'busy', false
    );
  end if;

  if target.stripe_checkout_creating
    and target.stripe_checkout_claimed_at > now() - interval '3 minutes' then
    return jsonb_build_object(
      'attempt', target.stripe_checkout_attempt,
      'session_id', null,
      'create', false,
      'busy', true
    );
  end if;

  update public.purchases
    set stripe_checkout_creating = true,
        stripe_checkout_claimed_at = now()
    where id = p_purchase_id;

  return jsonb_build_object(
    'attempt', target.stripe_checkout_attempt,
    'session_id', null,
    'create', true,
    'busy', false
  );
end;
$$;


ALTER FUNCTION "public"."claim_purchase_checkout"("p_purchase_id" "uuid", "p_buyer_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."complete_online_purchase"("p_purchase_id" "uuid", "p_listing_id" bigint, "p_checkout_session_id" "text", "p_payment_intent_id" "text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  candidate_listing_id bigint;
  target_listing_id bigint;
  target_status text;
  target_method text;
  target_session_id text;
begin
  select p.listing_id
    into candidate_listing_id
    from public.purchases p
    where p.id = p_purchase_id;

  if not found then
    raise exception 'Purchase request not found'
      using errcode = 'P0002';
  end if;

  perform 1
    from public.listings l
    where l.id = candidate_listing_id
    for update;

  select p.listing_id, p.status, p.payment_method, p.stripe_checkout_session_id
    into target_listing_id, target_status, target_method, target_session_id
    from public.purchases p
    where p.id = p_purchase_id
    for update;

  if not found
    or target_listing_id is distinct from p_listing_id
    or target_method is distinct from 'online'
    or target_session_id is distinct from p_checkout_session_id then
    raise exception 'Payment does not match an active purchase'
      using errcode = '23514';
  end if;

  if target_status = 'completed' then
    return;
  end if;

  if target_status <> 'accepted' then
    raise exception 'Purchase is not awaiting online payment'
      using errcode = '23514';
  end if;

  if not exists (
    select 1
    from public.listings l
    where l.id = target_listing_id
      and l.status = 'Reserved'
  ) then
    raise exception 'Listing is no longer reserved for this purchase'
      using errcode = '23514';
  end if;

  update public.purchases
    set status = 'completed',
        stripe_payment_intent_id = p_payment_intent_id,
        paid_at = now()
    where id = p_purchase_id;

  update public.listings
    set status = 'Sold'
    where id = target_listing_id;
end;
$$;


ALTER FUNCTION "public"."complete_online_purchase"("p_purchase_id" "uuid", "p_listing_id" bigint, "p_checkout_session_id" "text", "p_payment_intent_id" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."confirm_cash_purchase"("p_purchase_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  target_listing_id bigint;
begin
  select p.listing_id
    into target_listing_id
    from public.purchases p
    where p.id = p_purchase_id
      and p.seller_id = auth.uid()
      and p.status = 'cash_pending'
      and p.payment_method = 'cash';

  if not found then
    raise exception 'This cash purchase is not awaiting seller confirmation'
      using errcode = '23514';
  end if;

  perform 1
    from public.listings l
    where l.id = target_listing_id
    for update;

  select p.listing_id
    into target_listing_id
    from public.purchases p
    where p.id = p_purchase_id
      and p.seller_id = auth.uid()
      and p.status = 'cash_pending'
      and p.payment_method = 'cash'
    for update;

  if not found or not exists (
    select 1
    from public.listings l
    where l.id = target_listing_id
      and l.status = 'Reserved'
  ) then
    raise exception 'The listing is no longer reserved for this purchase'
      using errcode = '23514';
  end if;

  update public.purchases
    set status = 'completed',
        paid_at = now()
    where id = p_purchase_id;

  update public.listings
    set status = 'Sold'
    where id = target_listing_id;
end;
$$;


ALTER FUNCTION "public"."confirm_cash_purchase"("p_purchase_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."enforce_purchase_status_update"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO 'public'
    AS $$
begin
  if old.buyer_id is distinct from new.buyer_id
    or old.seller_id is distinct from new.seller_id
    or old.listing_id is distinct from new.listing_id
    or old.price is distinct from new.price
    or old.created_at is distinct from new.created_at
  then
    raise exception
      using
        errcode = '42501',
        message = 'Only purchase status may be changed by the seller';
  end if;

  if old.status is not distinct from new.status then
    if coalesce(auth.role(), '') <> 'service_role'
      and current_user not in ('postgres', 'supabase_admin') then
      raise exception
        using
          errcode = '42501',
          message = 'Only trusted checkout operations may update checkout metadata';
    end if;

    if (to_jsonb(old) - array[
          'stripe_checkout_session_id',
          'stripe_checkout_attempt',
          'stripe_checkout_creating',
          'stripe_checkout_claimed_at'
        ])
      is distinct from
       (to_jsonb(new) - array[
          'stripe_checkout_session_id',
          'stripe_checkout_attempt',
          'stripe_checkout_creating',
          'stripe_checkout_claimed_at'
        ]) then
      raise exception
        using
          errcode = '42501',
          message = 'Only checkout metadata may be changed without a purchase status change';
    end if;

    return new;
  end if;

  if old.status <> 'pending'
    or new.status not in ('accepted', 'declined') then
    raise exception
      using
        errcode = '42501',
        message = 'Purchase requests may only change from pending to accepted or declined';
  end if;

  return new;
end;
$$;


ALTER FUNCTION "public"."enforce_purchase_status_update"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."expire_purchase_checkout"("p_purchase_id" "uuid", "p_checkout_session_id" "text", "p_checkout_attempt" integer DEFAULT NULL::integer) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
begin
  update public.purchases
    set stripe_checkout_session_id = null,
        stripe_checkout_attempt = stripe_checkout_attempt + 1,
        stripe_checkout_creating = false,
        stripe_checkout_claimed_at = null
    where id = p_purchase_id
      and status = 'accepted'
      and payment_method = 'online'
      and (p_checkout_attempt is null or stripe_checkout_attempt = p_checkout_attempt)
      and (
        stripe_checkout_session_id = p_checkout_session_id
        or (stripe_checkout_session_id is null and stripe_checkout_creating)
      );
end;
$$;


ALTER FUNCTION "public"."expire_purchase_checkout"("p_purchase_id" "uuid", "p_checkout_session_id" "text", "p_checkout_attempt" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."guard_listing_moderation_and_reservation"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO 'public'
    AS $$
begin
  if coalesce(auth.role(), '') <> 'service_role'
    and current_user not in ('postgres', 'supabase_admin') then
    if new.removed_at is distinct from old.removed_at then
      raise exception 'Only an administrator can moderate a listing'
        using errcode = '42501';
    end if;

    if new.status = 'Reserved'
      or (old.status in ('Reserved', 'Sold') and new.status is distinct from old.status) then
      raise exception 'Listing reservations and completed sales cannot be changed directly'
        using errcode = '42501';
    end if;
  end if;

  return new;
end;
$$;


ALTER FUNCTION "public"."guard_listing_moderation_and_reservation"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."guard_profile_stripe_account_id"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO 'public'
    AS $$
begin
  if coalesce(auth.role(), '') <> 'service_role'
    and current_user not in ('postgres', 'supabase_admin') then
    if (tg_op = 'INSERT' and new.stripe_account_id is not null)
      or (tg_op = 'UPDATE' and new.stripe_account_id is distinct from old.stripe_account_id) then
      raise exception 'Stripe account links can only be changed by trusted server-side operations'
        using errcode = '42501';
    end if;
  end if;

  return new;
end;
$$;


ALTER FUNCTION "public"."guard_profile_stripe_account_id"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."guard_purchase_state_changes"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO 'public'
    AS $$
begin
  if coalesce(auth.role(), '') <> 'service_role'
    and current_user not in ('postgres', 'supabase_admin') then
    if new.listing_id is distinct from old.listing_id
      or new.buyer_id is distinct from old.buyer_id
      or new.seller_id is distinct from old.seller_id
      or new.price is distinct from old.price
      or new.status is distinct from old.status
      or new.payment_method is distinct from old.payment_method
      or new.stripe_checkout_session_id is distinct from old.stripe_checkout_session_id
      or new.stripe_checkout_attempt is distinct from old.stripe_checkout_attempt
      or new.stripe_checkout_creating is distinct from old.stripe_checkout_creating
      or new.stripe_checkout_claimed_at is distinct from old.stripe_checkout_claimed_at
      or new.stripe_payment_intent_id is distinct from old.stripe_payment_intent_id
      or new.paid_at is distinct from old.paid_at then
      raise exception 'Purchase state can only be changed by an approved marketplace action'
        using errcode = '42501';
    end if;
  end if;

  return new;
end;
$$;


ALTER FUNCTION "public"."guard_purchase_state_changes"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."handle_new_user"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  insert into public.profiles (id, full_name, email)
  values (
    new.id,
    new.raw_user_meta_data ->> 'full_name',
    new.email
  )
  on conflict (id) do update
  set
    full_name = excluded.full_name,
    email = excluded.email,
    updated_at = now();

  return new;
end;
$$;


ALTER FUNCTION "public"."handle_new_user"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."prevent_profile_role_escalation"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
begin
  if coalesce(auth.role(), '') = 'service_role'
    or session_user in ('postgres', 'supabase_admin') then
    return new;
  end if;

  if tg_op = 'INSERT' then
    new.role := 'student';
  elsif new.role is distinct from old.role then
    raise exception 'Only trusted server-side operations can change profile roles'
      using errcode = '42501';
  end if;

  return new;
end;
$$;


ALTER FUNCTION "public"."prevent_profile_role_escalation"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."release_purchase_checkout_claim"("p_purchase_id" "uuid", "p_buyer_id" "uuid", "p_checkout_attempt" integer) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
begin
  update public.purchases
    set stripe_checkout_creating = false,
        stripe_checkout_claimed_at = null
    where id = p_purchase_id
      and buyer_id = p_buyer_id
      and status = 'accepted'
      and stripe_checkout_session_id is null
      and stripe_checkout_attempt = p_checkout_attempt;
end;
$$;


ALTER FUNCTION "public"."release_purchase_checkout_claim"("p_purchase_id" "uuid", "p_buyer_id" "uuid", "p_checkout_attempt" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."respond_to_purchase_request"("p_purchase_id" "uuid", "p_decision" "text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  target_listing_id bigint;
  target_seller_id uuid;
  target_status text;
begin
  if auth.uid() is null
    or p_decision is null
    or p_decision not in ('accepted', 'declined') then
    raise exception 'Invalid purchase decision'
      using errcode = '42501';
  end if;

  select p.listing_id
    into target_listing_id
    from public.purchases p
    where p.id = p_purchase_id
      and p.seller_id = auth.uid();

  if not found then
    raise exception 'Purchase request not found'
      using errcode = 'P0002';
  end if;

  perform 1
    from public.listings l
    where l.id = target_listing_id
    for update;

  select p.seller_id, p.status
    into target_seller_id, target_status
    from public.purchases p
    where p.id = p_purchase_id
    for update;

  if target_seller_id is distinct from auth.uid()
    or target_status is distinct from 'pending' then
    raise exception 'This purchase request is no longer pending'
      using errcode = '23514';
  end if;

  if p_decision = 'declined' then
    update public.purchases
      set status = 'declined'
      where id = p_purchase_id;
    return;
  end if;

  if exists (
    select 1
    from public.listings l
    where l.id = target_listing_id
      and (l.status <> 'Available' or l.removed_at is not null)
  ) then
    raise exception 'This listing is no longer available'
      using errcode = '23514';
  end if;

  update public.listings
    set status = 'Reserved'
    where id = target_listing_id;

  update public.purchases
    set status = 'accepted'
    where id = p_purchase_id;

  update public.purchases
    set status = 'declined'
    where listing_id = target_listing_id
      and id <> p_purchase_id
      and status = 'pending';
end;
$$;


ALTER FUNCTION "public"."respond_to_purchase_request"("p_purchase_id" "uuid", "p_decision" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."save_purchase_checkout"("p_purchase_id" "uuid", "p_buyer_id" "uuid", "p_checkout_attempt" integer, "p_checkout_session_id" "text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
begin
  update public.purchases p
    set stripe_checkout_session_id = p_checkout_session_id,
        stripe_checkout_creating = false,
        stripe_checkout_claimed_at = null
    where p.id = p_purchase_id
      and p.buyer_id = p_buyer_id
      and p.status = 'accepted'
      and p.payment_method = 'online'
      and p.stripe_checkout_attempt = p_checkout_attempt
      and p.stripe_checkout_creating
      and exists (
        select 1
        from public.listings l
        where l.id = p.listing_id
          and l.status = 'Reserved'
      );

  if not found then
    raise exception 'Purchase changed before checkout could be saved'
      using errcode = '23514';
  end if;
end;
$$;


ALTER FUNCTION "public"."save_purchase_checkout"("p_purchase_id" "uuid", "p_buyer_id" "uuid", "p_checkout_attempt" integer, "p_checkout_session_id" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."validate_purchase_request_insert"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'public', 'auth'
    AS $$
declare
  target_listing public.listings%rowtype;
begin
  if new.buyer_id <> auth.uid()
    or new.status <> 'pending'
    or new.payment_method <> 'online' then
    raise exception 'Purchase requests must be created by the signed-in buyer'
      using errcode = '42501';
  end if;

  select *
    into target_listing
    from public.listings
    where id = new.listing_id
    for update;

  if not found
    or target_listing.seller_id <> new.seller_id
    or target_listing.status <> 'Available'
    or target_listing.removed_at is not null then
    raise exception 'This listing is no longer available'
      using errcode = '23514';
  end if;

  new.price := target_listing.price;
  return new;
end;
$$;


ALTER FUNCTION "public"."validate_purchase_request_insert"() OWNER TO "postgres";

SET default_tablespace = '';

SET default_table_access_method = "heap";


CREATE TABLE IF NOT EXISTS "public"."conversations" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "listing_id" bigint NOT NULL,
    "buyer_id" "uuid" NOT NULL,
    "seller_id" "uuid" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "conversations_participants_differ" CHECK (("buyer_id" <> "seller_id"))
);


ALTER TABLE "public"."conversations" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."favorites" (
    "user_id" "uuid" NOT NULL,
    "listing_id" bigint NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."favorites" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."listings" (
    "id" bigint NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "title" "text",
    "description" "text",
    "category" "text",
    "seller" "text",
    "price" "text",
    "image" "text",
    "emoji" "text",
    "seller_id" "uuid",
    "image_url" "text",
    "images" "text"[] DEFAULT '{}'::"text"[] NOT NULL,
    "status" "text" DEFAULT 'Available'::"text" NOT NULL,
    "removed_at" timestamp with time zone,
    CONSTRAINT "listings_status_check" CHECK (("status" = ANY (ARRAY['Available'::"text", 'Pending'::"text", 'Reserved'::"text", 'Sold'::"text"])))
);


ALTER TABLE "public"."listings" OWNER TO "postgres";


ALTER TABLE "public"."listings" ALTER COLUMN "id" ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME "public"."listings_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE TABLE IF NOT EXISTS "public"."messages" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "conversation_id" "uuid" NOT NULL,
    "listing_id" bigint NOT NULL,
    "sender_id" "uuid" NOT NULL,
    "recipient_id" "uuid" NOT NULL,
    "body" "text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "messages_body_check" CHECK (("length"(TRIM(BOTH FROM "body")) > 0)),
    CONSTRAINT "messages_participants_differ" CHECK (("sender_id" <> "recipient_id"))
);


ALTER TABLE "public"."messages" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."profiles" (
    "id" "uuid" NOT NULL,
    "full_name" "text",
    "email" "text",
    "avatar_url" "text",
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "stripe_account_id" "text",
    "role" "text" DEFAULT 'student'::"text" NOT NULL,
    CONSTRAINT "profiles_role_check" CHECK (("role" = ANY (ARRAY['student'::"text", 'staff'::"text", 'admin'::"text"])))
);


ALTER TABLE "public"."profiles" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."purchases" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "listing_id" bigint NOT NULL,
    "buyer_id" "uuid" NOT NULL,
    "seller_id" "uuid" NOT NULL,
    "price" "text" NOT NULL,
    "status" "text" DEFAULT 'pending'::"text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "payment_method" "text" DEFAULT 'online'::"text" NOT NULL,
    "stripe_checkout_session_id" "text",
    "stripe_checkout_attempt" integer DEFAULT 0 NOT NULL,
    "stripe_checkout_creating" boolean DEFAULT false NOT NULL,
    "stripe_checkout_claimed_at" timestamp with time zone,
    "stripe_payment_intent_id" "text",
    "paid_at" timestamp with time zone,
    CONSTRAINT "purchases_checkout_attempt_check" CHECK (("stripe_checkout_attempt" >= 0)),
    CONSTRAINT "purchases_participants_differ" CHECK (("buyer_id" <> "seller_id")),
    CONSTRAINT "purchases_payment_method_check" CHECK (("payment_method" = ANY (ARRAY['online'::"text", 'cash'::"text"]))),
    CONSTRAINT "purchases_price_check" CHECK (("length"(TRIM(BOTH FROM "price")) > 0)),
    CONSTRAINT "purchases_status_check" CHECK (("status" = ANY (ARRAY['pending'::"text", 'accepted'::"text", 'declined'::"text", 'cancelled'::"text", 'completed'::"text", 'cash_pending'::"text"])))
);


ALTER TABLE "public"."purchases" OWNER TO "postgres";


CREATE OR REPLACE VIEW "public"."seller_public_profiles" WITH ("security_barrier"='true', "security_invoker"='false') AS
 SELECT "id",
    "full_name",
    "avatar_url"
   FROM "public"."profiles";


ALTER VIEW "public"."seller_public_profiles" OWNER TO "postgres";


ALTER TABLE ONLY "public"."conversations"
    ADD CONSTRAINT "conversations_listing_participants_unique" UNIQUE ("listing_id", "buyer_id", "seller_id");



ALTER TABLE ONLY "public"."conversations"
    ADD CONSTRAINT "conversations_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."favorites"
    ADD CONSTRAINT "favorites_pkey" PRIMARY KEY ("user_id", "listing_id");



ALTER TABLE ONLY "public"."listings"
    ADD CONSTRAINT "listings_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."messages"
    ADD CONSTRAINT "messages_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."profiles"
    ADD CONSTRAINT "profiles_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."purchases"
    ADD CONSTRAINT "purchases_pkey" PRIMARY KEY ("id");



CREATE INDEX "favorites_listing_idx" ON "public"."favorites" USING "btree" ("listing_id");



CREATE INDEX "messages_conversation_created_idx" ON "public"."messages" USING "btree" ("conversation_id", "created_at");



CREATE UNIQUE INDEX "profiles_stripe_account_id_unique" ON "public"."profiles" USING "btree" ("stripe_account_id") WHERE ("stripe_account_id" IS NOT NULL);



CREATE INDEX "purchases_buyer_created_idx" ON "public"."purchases" USING "btree" ("buyer_id", "created_at" DESC);



CREATE INDEX "purchases_listing_created_idx" ON "public"."purchases" USING "btree" ("listing_id", "created_at" DESC);



CREATE UNIQUE INDEX "purchases_one_active_request_idx" ON "public"."purchases" USING "btree" ("listing_id", "buyer_id") WHERE ("status" = ANY (ARRAY['pending'::"text", 'accepted'::"text"]));



CREATE INDEX "purchases_seller_created_idx" ON "public"."purchases" USING "btree" ("seller_id", "created_at" DESC);



CREATE OR REPLACE TRIGGER "listings_guard_moderation_and_reservation" BEFORE UPDATE OF "status", "removed_at" ON "public"."listings" FOR EACH ROW EXECUTE FUNCTION "public"."guard_listing_moderation_and_reservation"();



CREATE OR REPLACE TRIGGER "profiles_guard_stripe_account_id" BEFORE INSERT ON "public"."profiles" FOR EACH ROW EXECUTE FUNCTION "public"."guard_profile_stripe_account_id"();



CREATE OR REPLACE TRIGGER "profiles_guard_stripe_account_id_update" BEFORE UPDATE OF "stripe_account_id" ON "public"."profiles" FOR EACH ROW EXECUTE FUNCTION "public"."guard_profile_stripe_account_id"();



CREATE OR REPLACE TRIGGER "profiles_prevent_role_escalation" BEFORE INSERT OR UPDATE OF "role" ON "public"."profiles" FOR EACH ROW EXECUTE FUNCTION "public"."prevent_profile_role_escalation"();



CREATE OR REPLACE TRIGGER "purchases_guard_state_changes" BEFORE UPDATE ON "public"."purchases" FOR EACH ROW EXECUTE FUNCTION "public"."guard_purchase_state_changes"();



CREATE OR REPLACE TRIGGER "purchases_status_update_guard" BEFORE UPDATE ON "public"."purchases" FOR EACH ROW EXECUTE FUNCTION "public"."enforce_purchase_status_update"();



CREATE OR REPLACE TRIGGER "purchases_validate_request_insert" BEFORE INSERT ON "public"."purchases" FOR EACH ROW EXECUTE FUNCTION "public"."validate_purchase_request_insert"();



ALTER TABLE ONLY "public"."conversations"
    ADD CONSTRAINT "conversations_buyer_id_fkey" FOREIGN KEY ("buyer_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."conversations"
    ADD CONSTRAINT "conversations_listing_id_fkey" FOREIGN KEY ("listing_id") REFERENCES "public"."listings"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."conversations"
    ADD CONSTRAINT "conversations_seller_id_fkey" FOREIGN KEY ("seller_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."favorites"
    ADD CONSTRAINT "favorites_listing_id_fkey" FOREIGN KEY ("listing_id") REFERENCES "public"."listings"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."favorites"
    ADD CONSTRAINT "favorites_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."listings"
    ADD CONSTRAINT "listings_seller_id_fkey" FOREIGN KEY ("seller_id") REFERENCES "auth"."users"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."listings"
    ADD CONSTRAINT "listings_seller_profile_fkey" FOREIGN KEY ("seller_id") REFERENCES "public"."profiles"("id") NOT VALID;



ALTER TABLE ONLY "public"."messages"
    ADD CONSTRAINT "messages_conversation_id_fkey" FOREIGN KEY ("conversation_id") REFERENCES "public"."conversations"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."messages"
    ADD CONSTRAINT "messages_listing_id_fkey" FOREIGN KEY ("listing_id") REFERENCES "public"."listings"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."messages"
    ADD CONSTRAINT "messages_recipient_id_fkey" FOREIGN KEY ("recipient_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."messages"
    ADD CONSTRAINT "messages_sender_id_fkey" FOREIGN KEY ("sender_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."profiles"
    ADD CONSTRAINT "profiles_id_fkey" FOREIGN KEY ("id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."purchases"
    ADD CONSTRAINT "purchases_buyer_id_fkey" FOREIGN KEY ("buyer_id") REFERENCES "auth"."users"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."purchases"
    ADD CONSTRAINT "purchases_listing_id_fkey" FOREIGN KEY ("listing_id") REFERENCES "public"."listings"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."purchases"
    ADD CONSTRAINT "purchases_seller_id_fkey" FOREIGN KEY ("seller_id") REFERENCES "auth"."users"("id") ON DELETE RESTRICT;



CREATE POLICY "Authenticated users can read active listings" ON "public"."listings" FOR SELECT TO "authenticated" USING ((("removed_at" IS NULL) OR (EXISTS ( SELECT 1
   FROM "public"."profiles" "p"
  WHERE (("p"."id" = "auth"."uid"()) AND ("p"."role" = 'admin'::"text"))))));



CREATE POLICY "Buyers can create conversations for valid listings" ON "public"."conversations" FOR INSERT TO "authenticated" WITH CHECK ((("buyer_id" = "auth"."uid"()) AND ("buyer_id" <> "seller_id") AND (EXISTS ( SELECT 1
   FROM "public"."listings" "l"
  WHERE (("l"."id" = "conversations"."listing_id") AND ("l"."seller_id" = "conversations"."seller_id") AND ("l"."removed_at" IS NULL))))));



CREATE POLICY "Buyers can create purchase requests for valid listings" ON "public"."purchases" FOR INSERT TO "authenticated" WITH CHECK ((("buyer_id" = "auth"."uid"()) AND ("buyer_id" <> "seller_id") AND ("status" = 'pending'::"text") AND ("payment_method" = 'online'::"text") AND (EXISTS ( SELECT 1
   FROM "public"."listings" "l"
  WHERE (("l"."id" = "purchases"."listing_id") AND ("l"."seller_id" = "purchases"."seller_id") AND ("l"."removed_at" IS NULL) AND (COALESCE("l"."status", 'Available'::"text") = 'Available'::"text"))))));



CREATE POLICY "Participants can read conversations" ON "public"."conversations" FOR SELECT TO "authenticated" USING ((("buyer_id" = "auth"."uid"()) OR ("seller_id" = "auth"."uid"())));



CREATE POLICY "Participants can read messages" ON "public"."messages" FOR SELECT TO "authenticated" USING ((EXISTS ( SELECT 1
   FROM "public"."conversations" "c"
  WHERE (("c"."id" = "messages"."conversation_id") AND (("c"."buyer_id" = "auth"."uid"()) OR ("c"."seller_id" = "auth"."uid"()))))));



CREATE POLICY "Participants can read purchase requests" ON "public"."purchases" FOR SELECT TO "authenticated" USING ((("buyer_id" = "auth"."uid"()) OR ("seller_id" = "auth"."uid"())));



CREATE POLICY "Participants can send messages" ON "public"."messages" FOR INSERT TO "authenticated" WITH CHECK ((("sender_id" = "auth"."uid"()) AND ("sender_id" <> "recipient_id") AND (EXISTS ( SELECT 1
   FROM "public"."conversations" "c"
  WHERE (("c"."id" = "messages"."conversation_id") AND ("c"."listing_id" = "messages"."listing_id") AND ((("c"."buyer_id" = "auth"."uid"()) AND ("c"."seller_id" = "messages"."recipient_id")) OR (("c"."seller_id" = "auth"."uid"()) AND ("c"."buyer_id" = "messages"."recipient_id"))))))));



CREATE POLICY "Sellers and admins can update listings" ON "public"."listings" FOR UPDATE TO "authenticated" USING ((("seller_id" = "auth"."uid"()) OR (EXISTS ( SELECT 1
   FROM "public"."profiles" "p"
  WHERE (("p"."id" = "auth"."uid"()) AND ("p"."role" = 'admin'::"text")))))) WITH CHECK ((("seller_id" = "auth"."uid"()) OR (EXISTS ( SELECT 1
   FROM "public"."profiles" "p"
  WHERE (("p"."id" = "auth"."uid"()) AND ("p"."role" = 'admin'::"text"))))));



CREATE POLICY "Sellers can create their own listings" ON "public"."listings" FOR INSERT TO "authenticated" WITH CHECK (("seller_id" = "auth"."uid"()));



CREATE POLICY "Sellers can delete their own listings" ON "public"."listings" FOR DELETE TO "authenticated" USING ((("seller_id" = "auth"."uid"()) AND (NOT (EXISTS ( SELECT 1
   FROM "public"."purchases" "p"
  WHERE ("p"."listing_id" = "listings"."id"))))));



CREATE POLICY "Sellers can update purchase request status" ON "public"."purchases" FOR UPDATE TO "authenticated" USING ((("seller_id" = "auth"."uid"()) AND ("status" = 'pending'::"text") AND (EXISTS ( SELECT 1
   FROM "public"."listings" "l"
  WHERE (("l"."id" = "purchases"."listing_id") AND ("l"."seller_id" = "auth"."uid"())))))) WITH CHECK ((("seller_id" = "auth"."uid"()) AND ("status" = ANY (ARRAY['accepted'::"text", 'declined'::"text"])) AND (EXISTS ( SELECT 1
   FROM "public"."listings" "l"
  WHERE (("l"."id" = "purchases"."listing_id") AND ("l"."seller_id" = "auth"."uid"()))))));



CREATE POLICY "Users can create their favorites" ON "public"."favorites" FOR INSERT TO "authenticated" WITH CHECK (("user_id" = "auth"."uid"()));



CREATE POLICY "Users can delete their favorites" ON "public"."favorites" FOR DELETE TO "authenticated" USING (("user_id" = "auth"."uid"()));



CREATE POLICY "Users can insert own profile" ON "public"."profiles" FOR INSERT TO "authenticated" WITH CHECK (("id" = "auth"."uid"()));



CREATE POLICY "Users can read their favorites" ON "public"."favorites" FOR SELECT TO "authenticated" USING (("user_id" = "auth"."uid"()));



CREATE POLICY "Users can read their own profile" ON "public"."profiles" FOR SELECT TO "authenticated" USING (("id" = "auth"."uid"()));



CREATE POLICY "Users can update own profile" ON "public"."profiles" FOR UPDATE TO "authenticated" USING (("id" = "auth"."uid"())) WITH CHECK (("id" = "auth"."uid"()));



ALTER TABLE "public"."conversations" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."favorites" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."listings" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."messages" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."profiles" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."purchases" ENABLE ROW LEVEL SECURITY;


GRANT USAGE ON SCHEMA "public" TO "postgres";
GRANT USAGE ON SCHEMA "public" TO "anon";
GRANT USAGE ON SCHEMA "public" TO "authenticated";
GRANT USAGE ON SCHEMA "public" TO "service_role";



REVOKE ALL ON FUNCTION "public"."admin_remove_listing"("p_listing_id" bigint) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."admin_remove_listing"("p_listing_id" bigint) TO "authenticated";
GRANT ALL ON FUNCTION "public"."admin_remove_listing"("p_listing_id" bigint) TO "service_role";



REVOKE ALL ON FUNCTION "public"."begin_cash_purchase"("p_purchase_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."begin_cash_purchase"("p_purchase_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."begin_cash_purchase"("p_purchase_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."cancel_purchase_request"("p_purchase_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."cancel_purchase_request"("p_purchase_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."cancel_purchase_request"("p_purchase_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."claim_purchase_checkout"("p_purchase_id" "uuid", "p_buyer_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."claim_purchase_checkout"("p_purchase_id" "uuid", "p_buyer_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."complete_online_purchase"("p_purchase_id" "uuid", "p_listing_id" bigint, "p_checkout_session_id" "text", "p_payment_intent_id" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."complete_online_purchase"("p_purchase_id" "uuid", "p_listing_id" bigint, "p_checkout_session_id" "text", "p_payment_intent_id" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."confirm_cash_purchase"("p_purchase_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."confirm_cash_purchase"("p_purchase_id" "uuid") TO "authenticated";
GRANT ALL ON FUNCTION "public"."confirm_cash_purchase"("p_purchase_id" "uuid") TO "service_role";



GRANT ALL ON FUNCTION "public"."enforce_purchase_status_update"() TO "anon";
GRANT ALL ON FUNCTION "public"."enforce_purchase_status_update"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."enforce_purchase_status_update"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."expire_purchase_checkout"("p_purchase_id" "uuid", "p_checkout_session_id" "text", "p_checkout_attempt" integer) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."expire_purchase_checkout"("p_purchase_id" "uuid", "p_checkout_session_id" "text", "p_checkout_attempt" integer) TO "service_role";



GRANT ALL ON FUNCTION "public"."guard_listing_moderation_and_reservation"() TO "anon";
GRANT ALL ON FUNCTION "public"."guard_listing_moderation_and_reservation"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."guard_listing_moderation_and_reservation"() TO "service_role";



GRANT ALL ON FUNCTION "public"."guard_profile_stripe_account_id"() TO "anon";
GRANT ALL ON FUNCTION "public"."guard_profile_stripe_account_id"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."guard_profile_stripe_account_id"() TO "service_role";



GRANT ALL ON FUNCTION "public"."guard_purchase_state_changes"() TO "anon";
GRANT ALL ON FUNCTION "public"."guard_purchase_state_changes"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."guard_purchase_state_changes"() TO "service_role";



GRANT ALL ON FUNCTION "public"."handle_new_user"() TO "anon";
GRANT ALL ON FUNCTION "public"."handle_new_user"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."handle_new_user"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."prevent_profile_role_escalation"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."prevent_profile_role_escalation"() TO "anon";
GRANT ALL ON FUNCTION "public"."prevent_profile_role_escalation"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."prevent_profile_role_escalation"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."release_purchase_checkout_claim"("p_purchase_id" "uuid", "p_buyer_id" "uuid", "p_checkout_attempt" integer) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."release_purchase_checkout_claim"("p_purchase_id" "uuid", "p_buyer_id" "uuid", "p_checkout_attempt" integer) TO "service_role";



REVOKE ALL ON FUNCTION "public"."respond_to_purchase_request"("p_purchase_id" "uuid", "p_decision" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."respond_to_purchase_request"("p_purchase_id" "uuid", "p_decision" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."respond_to_purchase_request"("p_purchase_id" "uuid", "p_decision" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."save_purchase_checkout"("p_purchase_id" "uuid", "p_buyer_id" "uuid", "p_checkout_attempt" integer, "p_checkout_session_id" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."save_purchase_checkout"("p_purchase_id" "uuid", "p_buyer_id" "uuid", "p_checkout_attempt" integer, "p_checkout_session_id" "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."validate_purchase_request_insert"() TO "anon";
GRANT ALL ON FUNCTION "public"."validate_purchase_request_insert"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."validate_purchase_request_insert"() TO "service_role";



GRANT ALL ON TABLE "public"."conversations" TO "anon";
GRANT ALL ON TABLE "public"."conversations" TO "authenticated";
GRANT ALL ON TABLE "public"."conversations" TO "service_role";



GRANT ALL ON TABLE "public"."favorites" TO "anon";
GRANT ALL ON TABLE "public"."favorites" TO "authenticated";
GRANT ALL ON TABLE "public"."favorites" TO "service_role";



GRANT INSERT,REFERENCES,DELETE,TRIGGER,TRUNCATE,MAINTAIN,UPDATE ON TABLE "public"."listings" TO "anon";
GRANT INSERT,REFERENCES,DELETE,TRIGGER,TRUNCATE,MAINTAIN,UPDATE ON TABLE "public"."listings" TO "authenticated";
GRANT ALL ON TABLE "public"."listings" TO "service_role";



GRANT SELECT("id") ON TABLE "public"."listings" TO "authenticated";



GRANT SELECT("created_at") ON TABLE "public"."listings" TO "authenticated";



GRANT SELECT("title") ON TABLE "public"."listings" TO "authenticated";



GRANT SELECT("description") ON TABLE "public"."listings" TO "authenticated";



GRANT SELECT("category") ON TABLE "public"."listings" TO "authenticated";



GRANT SELECT("price") ON TABLE "public"."listings" TO "authenticated";



GRANT SELECT("image") ON TABLE "public"."listings" TO "authenticated";



GRANT SELECT("seller_id") ON TABLE "public"."listings" TO "authenticated";



GRANT SELECT("image_url") ON TABLE "public"."listings" TO "authenticated";



GRANT SELECT("images") ON TABLE "public"."listings" TO "authenticated";



GRANT SELECT("status") ON TABLE "public"."listings" TO "authenticated";



GRANT SELECT("removed_at") ON TABLE "public"."listings" TO "authenticated";



GRANT ALL ON SEQUENCE "public"."listings_id_seq" TO "anon";
GRANT ALL ON SEQUENCE "public"."listings_id_seq" TO "authenticated";
GRANT ALL ON SEQUENCE "public"."listings_id_seq" TO "service_role";



GRANT ALL ON TABLE "public"."messages" TO "anon";
GRANT ALL ON TABLE "public"."messages" TO "authenticated";
GRANT ALL ON TABLE "public"."messages" TO "service_role";



GRANT ALL ON TABLE "public"."profiles" TO "anon";
GRANT ALL ON TABLE "public"."profiles" TO "authenticated";
GRANT ALL ON TABLE "public"."profiles" TO "service_role";



GRANT ALL ON TABLE "public"."purchases" TO "anon";
GRANT ALL ON TABLE "public"."purchases" TO "authenticated";
GRANT ALL ON TABLE "public"."purchases" TO "service_role";



GRANT SELECT ON TABLE "public"."seller_public_profiles" TO "authenticated";



ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "anon";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "authenticated";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "service_role";






ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "anon";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "authenticated";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "service_role";






ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "anon";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "authenticated";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "service_role";
