# V19 — Préparation de la suppression définitive d'un participant

## Statut
Document de préparation uniquement. Aucune migration n'a été exécutée sur Supabase.
Cible exclusive : projet V19 de test `uqyvfkjgitufaxmswjzv`, branche GitHub `v19-preparation-production`.
Ne jamais exécuter sur V18 ou sur le projet de production.

## Comportement validé
- Suppression définitive de l'identité Supabase Auth et de la ligne `public.allowed_users`.
- Refus de supprimer son propre compte ou un autre administrateur.
- Annulation des réservations futures, qu'elles soient `booked` ou `waitlist`.
- Journalisation avant suppression avec nom, e-mail, statut précédent et auteur `admin`.
- Pour chaque séance libérée par une réservation `booked`, promotion de la première personne en attente selon `position NULLS LAST, created_at`, puis renumérotation de la file.
- Conservation des réservations passées et des noms affichés dans les historiques.
- Conservation du nom du créateur des séances exceptionnelles même après suppression de son compte.
- Confirmation explicite dans l'interface d'administration.

## Ordre impératif de réalisation

### 1. Précontrôles SQL — lecture seule
Avant toute migration, contrôler :
- toutes les réservations dont `bookings.full_name` serait impossible à renseigner ;
- les réservations avec `user_id IS NULL` ;
- les éventuels doublons de réservations par participant et séance ;
- les séances futures avec réservations `booked` et `waitlist` ;
- les noms des contraintes FK réelles ;
- les signatures et droits EXECUTE des RPC concernées.

Ne pas poursuivre si une réservation ne peut pas recevoir un nom fiable.

### 2. Colonnes de conservation
Ajouter `bookings.full_name` et la renseigner depuis `allowed_users` avant de modifier la FK.
Ajouter `extra_sessions.created_by_name` et la renseigner depuis `allowed_users`.
Vérifier que toutes les lignes historiques disposent d'un nom avant de rendre la colonne de réservation obligatoire.

### 3. Clés étrangères
Seulement après validation des colonnes de conservation :
- rendre `bookings.user_id` nullable ;
- remplacer la FK `bookings.user_id → allowed_users.id ON DELETE CASCADE` par `ON DELETE SET NULL` ;
- remplacer la FK `extra_sessions.created_by → allowed_users.id ON DELETE NO ACTION` par `ON DELETE SET NULL`.
Les colonnes de nom restent les références historiques.

### 4. RPC à adapter et tester
Les fonctions suivantes ne doivent plus dépendre d'une jointure obligatoire vers `allowed_users` pour afficher l'historique :
- `admin_session_attendees`
- `admin_session_detail`
- `session_participants`

Les fonctions d'inscription doivent enregistrer le nom au moment de la réservation :
- `book_session`
- `admin_book_user`

La fonction de suppression de données doit être une RPC transactionnelle protégée par `me_is_admin()`. Elle doit verrouiller chaque séance avec `pg_advisory_xact_lock(hashtext(session_date::text))`, insérer les traces d'annulation avant de supprimer les réservations, promouvoir une seule personne si une place `booked` est libérée, puis appeler la logique de réordonnancement de la file.

### 5. Edge Function delete-user
Créer `supabase/functions/delete-user/index.ts` (dans l'arborescence de déploiement retenue).
- Vérifier le JWT du demandeur avec `auth.getUser(token)`.
- Vérifier que le demandeur est un administrateur actif dans `allowed_users`.
- Appeler la RPC de suppression avec le JWT de l'administrateur (ne pas appeler une RPC fondée sur `auth.uid()` avec la clé service seule).
- Supprimer ensuite l'utilisateur Auth avec le client service-role.
- Ne jamais exposer la clé service-role dans le navigateur ou dans le dépôt.
- Retourner des erreurs explicites et permettre une reprise si la suppression Auth échoue après le nettoyage SQL.

### 6. Interface
Dans `index.html`, remplacer le bouton « Archiver » par « Supprimer définitivement ».
Appeler `sb.functions.invoke('delete-user', { body: { user_id: id } })`.
Afficher une confirmation explicite mentionnant l'annulation des réservations futures et la conservation des historiques.
Ne pas modifier les autres éléments de l'interface.

## Tests obligatoires avant toute bascule
1. Suppression refusée pour soi-même.
2. Suppression refusée pour un autre administrateur.
3. Suppression d'un participant avec une réservation future `booked` : annulation tracée et promotion du premier de la file.
4. Suppression d'un participant uniquement en liste d'attente : annulation tracée, file renumérotée sans promotion indue.
5. Suppression avec plusieurs séances futures.
6. Historique passé toujours visible avec le nom du participant supprimé.
7. Journal des annulations toujours complet.
8. Séance exceptionnelle créée par le participant toujours conservée avec son nom de créateur.
9. Auth supprimé et connexion refusée.
10. Aucune modification du projet V18 et aucune publication en production.

## Limites actuelles
Les définitions SQL complètes de `admin_session_attendees`, `admin_session_detail`, `session_participants`, `book_session` et `admin_book_user` doivent être relues avant d'écrire leur remplacement exact. La définition de `cancel_booking` fournie confirme la règle de promotion ; `resequence_waitlist` ne fait que renuméroter et ne promeut personne.
