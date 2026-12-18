-- A short payment at Cash out used to close the visit with no trace: ticked fees were cleared and the
-- client's page said nothing was owing. Now the screen asks (see web/staff/app.js) and, when staff choose
-- "leave it owing", this records the unpaid part as an open balance for the client.
--
-- The visit's sale and its HST stay recorded on the visit day (that is when the sale happened).
-- balances.unpaid_of marks the balance as the unpaid part of that visit, so when it is collected later
-- it is not counted as a second sale of HST.

alter table public.balances add column if not exists unpaid_of uuid references public.appointments (id) on delete set null;

create or replace function public.close_with_payment_owing(p_appointment uuid, p_payments jsonb,
  p_fees uuid[] default '{}'::uuid[], p_goodwill jsonb default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare paid numeric; a public.appointments; prod numeric; svc numeric; gw numeric; fee numeric; bill numeric;
        got numeric; tips numeric; short numeric := 0;
begin
  paid := public.close_with_payment(p_appointment, p_payments, p_fees, p_goodwill);   -- checks staff, closes, splits
  select * into a from public.appointments where id = p_appointment;
  prod := private.visit_products(p_appointment);
  svc := private.appointment_total(p_appointment) - prod;
  gw := private.goodwill_charged(p_appointment);
  if gw is not null then svc := least(gw, svc); end if;
  select coalesce(sum(amount), 0) into fee from public.balances where applied_to = p_appointment and status = 'applied';
  bill := round((svc + prod) * 1.13, 2) + fee;
  select coalesce(sum(amount), 0), coalesce(sum(tip), 0) into got, tips from public.payments where appointment_id = p_appointment;
  short := round(bill - (got - tips), 2);
  if short > 0 then
    insert into public.balances (client_id, appointment_id, unpaid_of, kind, amount, status, reason, created_by)
    values (a.client_id, p_appointment, p_appointment, 'other', short, 'open',
            'Unpaid part of the visit on ' || to_char(a.starts_at at time zone 'America/Toronto', 'Mon FMDD, YYYY')
              || ': paid ' || private.money_text(got - tips) || ' of ' || private.money_text(bill),
            (select auth.uid()));
  end if;
  return jsonb_build_object('paid', paid, 'bill', bill, 'owing', greatest(short, 0));
end;
$$;
revoke all on function public.close_with_payment_owing(uuid, jsonb, uuid[], jsonb) from public, anon;
grant execute on function public.close_with_payment_owing(uuid, jsonb, uuid[], jsonb) to authenticated;

-- Same as before (goodwill recording), plus: no HST counted again on an unpaid part collected later.
CREATE OR REPLACE FUNCTION private.split_visit_payments(p_appointment uuid, p_tip numeric DEFAULT NULL::numeric)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare svc numeric; prod numeric; fee numeric; svc_hst numeric; fee_hst numeric; bill numeric; paid numeric;
        v_tip numeric; typed boolean; n int; r record; i int := 0; gw numeric;
        left_svc numeric; left_prod numeric; left_fee numeric; left_hst numeric; left_tip numeric; share numeric;
begin
  if p_appointment is null then return; end if;
  select coalesce(sum(amount), 0), count(*) into paid, n from public.payments where appointment_id = p_appointment;
  if n = 0 then return; end if;
  prod := private.visit_products(p_appointment);
  svc := private.appointment_total(p_appointment) - prod;
  gw := private.goodwill_charged(p_appointment);
  if gw is not null then svc := least(gw, svc); end if;  -- goodwill: billed at the agreed price
  select coalesce(sum(amount), 0) into fee from public.balances
   where applied_to = p_appointment and status = 'applied';
  svc_hst := round((svc + prod) * 0.13, 2);
  -- The unpaid part of an earlier visit (balances.unpaid_of) had its HST recorded on that visit's day.
  select round(coalesce(sum(amount), 0) * 13 / 113.0, 2) into fee_hst from public.balances
   where applied_to = p_appointment and status = 'applied' and unpaid_of is null;
  bill := round((svc + prod) * 1.13, 2) + fee;
  if p_tip is not null then
    v_tip := greatest(round(p_tip, 2), 0); typed := true;
  elsif exists (select 1 from public.payments where appointment_id = p_appointment and tip_entered) then
    select coalesce(sum(p.tip), 0) into v_tip from public.payments p where p.appointment_id = p_appointment;
    typed := true;
  else
    v_tip := greatest(round(paid - bill, 2), 0); typed := false;
  end if;
  left_svc := svc; left_prod := prod; left_fee := fee; left_hst := svc_hst + fee_hst; left_tip := v_tip;
  for r in select id, amount from public.payments where appointment_id = p_appointment order by amount, id loop
    i := i + 1;
    if i < n then
      share := case when paid > 0 then r.amount / paid else 1.0 / n end;
      update public.payments set services = round(svc * share, 2), products = round(prod * share, 2), fees = round(fee * share, 2),
             hst = round((svc_hst + fee_hst) * share, 2), tip = round(v_tip * share, 2), tip_entered = typed
       where id = r.id;
      left_svc := left_svc - round(svc * share, 2); left_prod := left_prod - round(prod * share, 2);
      left_fee := left_fee - round(fee * share, 2);
      left_hst := left_hst - round((svc_hst + fee_hst) * share, 2); left_tip := left_tip - round(v_tip * share, 2);
    else
      update public.payments set services = left_svc, products = left_prod, fees = left_fee, hst = left_hst,
             tip = left_tip, tip_entered = typed
       where id = r.id;
    end if;
  end loop;
end;
$function$;
