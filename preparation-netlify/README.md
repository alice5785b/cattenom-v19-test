# Préparation V19 — annulation des séances habituelles

**Branche :** `v19-preparation-production`  
**Application :** Renforcement musculaire Cattenom  
**Projet Supabase V19 :** `uqyvfkjgitufaxmswjzv`  
**URL de production à préserver :** https://renfomusculairecattenom.netlify.app/

> **État : préparation uniquement.** Aucun SQL n'a été exécuté et aucun déploiement Netlify n'a été lancé. Ne pas appliquer ces changements à V18.

## Ce qui est regroupé

1. **Interface participant — `index.html`**
   - Les séances habituelles annulées sont affichées séparément des séances à venir.
   - Le badge « ANNULÉE » est visible.
   - Aucune action de réservation ou d'annulation d'inscription n'est proposée sur ces séances.

2. **Interface administration — `index.html`**
   - Les séances habituelles annulées apparaissent dans le panneau « Séances à venir » de l'onglet Séances.
   - Le bouton de rétablissement appelle la fonction existante `admin_restore_regular_session`.
   - Les séances exceptionnelles annulées restent dans leur panneau actuel.

3. **Migration SQL — `preparation-netlify/sql/02-seances-habituelles-annulees-V19.sql`**
   - Ajoute `cancelled_session_date` pour mémoriser la date réellement planifiée lorsqu'une séance déplacée est annulée.
   - Archive les personnes inscrites et en liste d'attente dans `booking_cancellations` avec `cancelled_by='admin'`.
   - Supprime les réservations actives de la séance annulée, sans promotion de la liste d'attente.
   - Bloque les nouvelles insertions et changements de date dans `bookings` pour une séance habituelle annulée.
   - Fournit les RPC de lecture pour les participants et l'administration.
   - Met à jour `admin_session_identity` pour reconnaître une séance annulée.

## Ordre de validation avant toute mise en service

- [ ] Vérifier dans Supabase V19 la définition actuelle de `admin_restore_regular_session` : le rétablissement doit seulement rouvrir la séance, sans recréer les anciennes inscriptions archivées.
- [ ] Vérifier les définitions et droits actuels de `v19_test_visible_sessions`, `admin_session_overview`, `booking_is_open` et `v19_test_guard_locked_booking`.
- [ ] Vérifier les droits d'exécution des RPC et les politiques RLS sur `session_exceptions`, `bookings` et `booking_cancellations`.
- [ ] Tester sur une séance future de test dans V19 : séance habituelle non déplacée, séance déplacée, séance avec inscrits et liste d'attente, séance sans inscription.
- [ ] Vérifier qu'aucune promotion de liste d'attente n'est déclenchée et que les archives affichent nom, e-mail, statut antérieur et date.
- [ ] Vérifier l'affichage participant et administrateur, puis le rétablissement.
- [ ] Seulement après validation, exécuter le SQL dans le projet Supabase V19.
- [ ] Tester sur une URL de prévisualisation isolée.
- [ ] Demander un accord explicite avant tout remplacement de la production.

## OneSignal et production

Les changements ci-dessus ne modifient pas OneSignal ni le domaine de production. Avant tout déploiement, comparer le worker et la configuration réellement utilisés par V18. Ne pas publier le worker modèle présent dans ce dépôt comme s'il s'agissait du worker V18 vérifié. Garder les clés REST côté serveur, jamais dans le frontend.

## Fichiers à consulter

- `index.html` — interface participante et administration.
- `preparation-netlify/sql/02-seances-habituelles-annulees-V19.sql` — migration SQL V19.
- `preparation-netlify/README.md` — ce récapitulatif et la checklist de validation.
