-- =============================================================================
-- 0010 — Droits d'accès de l'API (Data API Supabase / PostgREST)
-- -----------------------------------------------------------------------------
-- Les projets Supabase récents n'exposent plus automatiquement les nouvelles
-- tables aux rôles de l'API. On accorde explicitement les privilèges : la RLS
-- (0008) reste le garde-fou ligne par ligne, ces GRANT ne font qu'ouvrir la porte.
-- `anon` (visiteur non connecté) n'a accès à aucune donnée métier.
-- =============================================================================

grant usage on schema public to anon, authenticated, service_role;

grant select, insert, update, delete on all tables in schema public to authenticated, service_role;
grant usage, select on all sequences in schema public to authenticated, service_role;
grant execute on all functions in schema public to authenticated, service_role;

revoke all on all tables in schema public from anon;
revoke execute on all functions in schema public from anon;

-- Les futures tables créées par ce même rôle reçoivent les mêmes droits.
alter default privileges in schema public grant select, insert, update, delete on tables to authenticated, service_role;
alter default privileges in schema public grant usage, select on sequences to authenticated, service_role;
alter default privileges in schema public grant execute on functions to authenticated, service_role;
