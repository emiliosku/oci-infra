#!/bin/bash
set -e

psql -v ON_ERROR_STOP=0 --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" <<-EOSQL
    -- PokeBinder database
    CREATE USER pokebinder WITH PASSWORD '${POKEBINDER_DB_PASSWORD}';
    CREATE DATABASE pokebinder OWNER pokebinder;

    -- AhoyApp database
    CREATE USER ahoyapp WITH PASSWORD '${AHOYAPP_DB_PASSWORD}';
    CREATE DATABASE ahoyapp OWNER ahoyapp;

    -- Poke-Battles database
    CREATE USER poke_battles WITH PASSWORD '${POKE_BATTLES_DB_PASSWORD}';
    CREATE DATABASE poke_battles OWNER poke_battles;

    -- pgcrypto extension for pokebinder (used by gen_random_uuid)
    \c pokebinder
    CREATE EXTENSION IF NOT EXISTS pgcrypto SCHEMA public;

    -- pgcrypto extension for poke_battles (used by gen_random_uuid)
    \c poke_battles
    CREATE EXTENSION IF NOT EXISTS pgcrypto SCHEMA public;
EOSQL