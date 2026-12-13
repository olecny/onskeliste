# Ønskelista: oppsett

> **Ferdig satt opp 13.12.2026:** Supabase-prosjekt `onskeliste` (org «olecny's Org», Free, eu-west-1),
> SQL kjørt, familiekode satt (står ikke her, repoet er offentlig), `config.js` koblet til. Stegene under er bare til referanse.

Siden ligger på GitHub Pages: **https://olecny.github.io/onskeliste/**
Dataene (ønsker, kjøp, passord) ligger i en gratis Supabase-database. Til den er koblet til, viser siden
«ikke koblet til databasen ennå».

## 1. Lag databasen (Supabase, gratis)
1. Gå til supabase.com → logg inn → **New project**. Navn `onskeliste`, plan **Free**, region **North EU (Stockholm)**.
   Lagre databasepassordet i passordbehandleren (siden trenger det ikke).
   *(Har du allerede laget `matkassa`-prosjektet, kan du bruke det i stedet. Tabellene heter `wish_*` og kolliderer ikke.)*
2. **SQL Editor → New query**: lim inn hele `supabase/onskeliste.sql` og trykk **Run**.
3. Velg familiekoden (den trengs bare første gang noen lager profil). I en ny query:
   ```sql
   update wish_settings set family_code = 'skriv-koden-her';
   ```

## 2. Koble siden til
**Project Settings → API Keys**: kopier **Project URL** og **anon public** / **publishable** key og gi dem til Claude,
eller lim dem inn i `config.js` og push. **Aldri** service_role/secret-nøkkelen.
(Begge verdiene er offentlige med vilje: tabellene er stengt, og siden kan bare kalle funksjoner som sjekker passord.)

## 3. Del med familien
Send lenken + familiekoden. Hver person skriver navnet sitt og velger et passord, da lages profilen.

## Godt å vite
- **Hemmelig:** databasen sender aldri kjøp der du selv er mottakeren, så det kan ikke ses selv med utviklerverktøy.
- **Fjerne ønsker:** krever bekreftelse. Er ønsket kjøpt, ser de andre det fortsatt (merket «fjernet»), og eieren kan legge det tilbake.
- **Bilder:** lim inn (⌘/Ctrl+V), dra inn, «Velg bilde» eller lim inn en bildelenke. Bildet krympes til maks 800 px.
- **Glemt passord:** slett personen og la dem lage profil på nytt (ønskene forsvinner), eller sett nytt passord i SQL Editor:
  ```sql
  update wish_members set pw_hash = extensions.crypt('nytt-passord', extensions.gen_salt('bf', 8)) where lower(name) = lower('Navn');
  ```
- **Etter jul:** hver person fjerner det de har fått. Vil dere starte helt på nytt: `delete from wish_purchases; delete from wish_items;`
- **Test lokalt:** `./test/run.sh` (27 sjekker mot en midlertidig Postgres). `KEEP=1 ./test/run.sh` → http://localhost:8765
