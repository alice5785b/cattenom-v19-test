# V19 — Suppression d'un participant

## Périmètre
- Projet V19 uniquement : `uqyvfkjgitufaxmswjzv`.
- Branche de préparation : `v19-preparation-production`.
- Ne jamais exécuter sur V18 ni sur la production.
- Aucun SQL n'a encore été exécuté et l'Edge Function n'a pas encore été déployée.

## Comportement demandé
Le bouton de l'interface affiche simplement **Supprimer**.

La suppression retire :
- le compte correspondant dans Supabase Auth ;
- la ligne du participant dans `public.allowed_users` ;
- toutes ses réservations passées et futures, en statut `booked` ou `waitlist` ;
- toutes ses lignes d'historique d'annulation.

Les séances exceptionnelles créées par ce participant restent en place. Leur colonne `created_by` est mise à NULL afin de permettre la suppression du participant.

Protections obligatoires :
- impossible de supprimer son propre compte ;
- impossible de supprimer un autre administrateur ;
- impossible de lancer la suppression sans session administrateur valide ;
- si le compte Auth correspondant n'est pas retrouvé, la suppression SQL est interrompue.

Pour chaque séance future où le participant occupait une place `booked`, une personne en attente est promue si une place est disponible (capacité 20). Les files d'attente de toutes les séances futures touchées sont ensuite renumérotées. La suppression d'une personne uniquement en liste d'attente ne déclenche pas de promotion.

## Fichiers préparés
1. `sql/01-suppression-participant-V19.sql` : crée la RPC transactionnelle `admin_delete_user_data(uuid)`.
2. `supabase/functions/delete-user/index.ts` : appelle la RPC avec le JWT de l'administrateur puis supprime le compte Auth via la clé service-role conservée côté serveur.
3. `index.html` : bouton **Supprimer**, confirmation expliquant que toutes les réservations et tout l'historique seront effacés.

## Ordre de mise en œuvre à respecter
1. Vérifier que le SQL Editor ouvert correspond bien au projet V19 `uqyvfkjgitufaxmswjzv`.
2. Exécuter le fichier SQL ci-dessus.
3. Déployer l'Edge Function `delete-user` sur ce même projet V19 avec les secrets Supabase fournis automatiquement à l'environnement Edge Function.
4. Vérifier les droits d'exécution de la RPC et les journaux de l'Edge Function.
5. Tester avec un compte participant de test : suppression d'une réservation future `booked` avec promotion, suppression d'une réservation `waitlist` sans promotion, suppression des lignes d'annulation, conservation d'une séance exceptionnelle, refus d'auto-suppression et refus de suppression d'un administrateur.
6. Vérifier que le compte Auth est supprimé et que l'utilisateur ne peut plus se connecter.

## Point de vigilance technique
La suppression SQL et la suppression Auth ne forment pas une transaction distribuée. Si l'appel Auth échoue après le nettoyage SQL, l'Edge Function renvoie une erreur partielle. Il faudra prévoir une reprise administrative de la suppression Auth avant d'utiliser cette fonctionnalité en production.

## État
Préparation GitHub uniquement. Aucun changement Supabase, aucun déploiement Edge Function, aucune publication Netlify et aucune modification V18/production.
