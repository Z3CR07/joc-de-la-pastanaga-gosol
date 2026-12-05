# 🥕 Joc de la Pastanaga

App web mobile-first per gestionar el joc. Sense frameworks ni build: HTML + JS pur.

| Fitxer | Què és |
|---|---|
| `index.html` | Tota l'app (jugador, estadístiques, admin). Per defecte funciona en **mode prova** amb `localStorage`. |
| `schema.sql` | Base de dades Supabase + tota la lògica del joc com a funcions RPC segures. |
| `api-supabase.js` | Adaptador: substitueix el mode local per Supabase sense tocar la interfície. |

## Com funciona la seguretat

- **Accés dels jugadors:** cada jugador té un **token** (enllaç `?token=...`, per WhatsApp) i un **PIN de 6 xifres** de reserva. El token es guarda al mòbil i ja no cal tornar-lo a posar.
- **Anti-trampes:** per marcar una mort cal el **codi de 3 xifres** que la víctima veu a la seva pantalla. 5 errors → bloqueig d'1 minut.
- **Ningú pot veure objectius aliens:** a Supabase les taules tenen RLS sense permisos de lectura; tot passa per funcions que comproven el token. Les estadístiques no exposen mai qui persegueix qui.
- **Cicle únic garantit:** el sorteig barreja i fa `j[i] → j[(i+1) % N]`. Totes les operacions (matar, retirar, revertir, afegir a mig joc) mantenen un sol cercle. El panell d'admin mostra en directe si el cicle és correcte.

---

## Pas 1 — Crear la base de dades a Supabase (gratis)

1. Ves a <https://supabase.com> → **Start your project** → crea un compte i un **New project** (regió: *West EU*). Apunta la contrasenya de la base de dades.
2. Al menú esquerre: **SQL Editor** → **New query**.
3. Obre `schema.sql`, **canvia** `CANVIA-AQUESTA-CONTRASENYA` (línia ~20) per la contrasenya d'admin que vulguis, enganxa-ho tot i prem **Run**.
   - Si l'executes una segona vegada, la línia `alter publication ...` donarà error perquè ja existeix: és normal, ignora-la.
4. Ves a **Project Settings → API** i copia:
   - **Project URL** (`https://xxxx.supabase.co`)
   - **anon public key** (és pública per disseny; la seguretat la fan les funcions).

## Pas 2 — Connectar l'app

1. Obre `api-supabase.js` i omple `SUPABASE_URL` i `SUPABASE_ANON_KEY`.
2. A `index.html`, busca el bloc `PER PASSAR A SUPABASE` i **descomenta** les dues línies `<script>`:
   ```html
   <script src="https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2"></script>
   <script src="api-supabase.js"></script>
   ```
3. Llestos: l'etiqueta "MODE PROVA", els PINs d'exemple i el botó de dades de prova desapareixen sols.

## Pas 3 — Publicar gratis

**Opció A — Netlify Drop (2 minuts, sense compte de GitHub)**
1. Ves a <https://app.netlify.com/drop>.
2. Arrossega la carpeta amb `index.html` i `api-supabase.js`.
3. Et dona una URL tipus `https://nom-aleatori.netlify.app`. A *Site configuration → Change site name* la pots canviar a `pastanaga-2026.netlify.app`.

**Opció B — Vercel (recomanat si vols anar actualitzant)**
1. Puja la carpeta a un repositori de GitHub.
2. <https://vercel.com> → **Add New → Project** → importa el repositori → *Framework preset: Other* → **Deploy**.
3. Cada `git push` republica automàticament.

> ⚠️ Fes el desplegament **abans** de copiar els enllaços dels jugadors: els enllaços es generen a partir de l'adreça on està oberta l'app.

## Pas 4 — Dia del joc

1. Entra a `https://la-teva-url/#/admin` amb la contrasenya d'admin.
2. **Importació massiva:** copia les columnes de l'Excel (Nom · Casa · Edat) i enganxa-les. També accepta `Nom; Cognoms; Casa; Edat`.
3. Envia a cada jugador el seu enllaç amb el botó **🟢 WhatsApp** (obre WhatsApp amb el missatge escrit) o **💬 Missatge** (el copia). També pots baixar el **CSV de credencials**.
4. Quan tothom hagi pagat i tingui l'enllaç: **🎲 Sortejar objectius i començar**.
5. Durant el joc: **🚪 Retirar** (abandonaments; la cadena es re-enllaça), **↩ Revertir** (morts per error; la víctima torna just després del seu assassí), **👁 Veure objectius** (per resoldre disputes).

## Notes i límits

- Pla gratuït de Supabase: de sobres per a 200 jugadors. Els projectes gratuïts es **pausen després d'1 setmana sense activitat**: entra-hi abans del joc si fa dies que no s'usa.
- El PIN de 6 xifres és més dèbil que l'enllaç amb token. Si et preocupa que algú provi PINs a l'atzar, recomana als jugadors fer servir l'enllaç i no publiquis la pantalla d'entrada per PIN.
- Si un jugador perd el mòbil, des de l'admin li pots tornar a enviar l'enllaç.
