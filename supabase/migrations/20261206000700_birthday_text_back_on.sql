-- Paste-in 72 (Dec 6, 2026): the birthday text stays ON (Ellice). It's a quiet surprise: it is NOT listed in the
-- VIP perks. Paste-in 71 switched the daily job off by mistake; this turns it back on, same time as before.
-- (The perk list keeps "A birthday photo and birthday bandana at their visit in their birthday month".)
do $$ begin
  if exists (select 1 from pg_namespace where nspname = 'cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'vip-birthdays';
    perform cron.schedule('vip-birthdays', '0 15 * * *', 'select private.queue_vip_birthdays();');  -- 10 am Toronto (11 am in summer)
  end if;
end $$;
