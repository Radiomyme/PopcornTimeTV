# Audit : l'app Mac face à l'app Apple TV (version 5.6.4)

Version auditée : 5.6.4 (commit `4e795d0`), le 6 décembre 2026.

**La question posée :** l'app Mac est-elle aussi performante, efficace et solide que l'app Apple TV, au niveau d'une grande app de streaming ?

**La méthode :**
- Huit auditeurs ont lu le code, chacun sur un axe : choix du lecteur, robustesse de la lecture, moteur torrent, fluidité de l'interface, images et mémoire, fil principal, fonctions par plateforme, démarrage et batterie.
- Chaque constat a été rouvert dans le code par un second relecteur chargé de le contredire. Un critique a ensuite cherché les oublis.
- J'ai revérifié moi-même les points majeurs. Le plus grave a été confirmé par un vrai test sur ce Mac (voir point 1).
- Le détail des 78 constats, avec fichiers et lignes, est dans [l'annexe](mac-vs-apple-tv-5.6.4-annexe.md).

**Résultat des vérifications :** 78 constats relevés. 53 confirmés, 24 confirmés en partie (réels mais exagérés), 1 réfuté. Une fois les doublons regroupés : 1 critique, 9 majeurs, une trentaine de mineurs, le reste en notes.

## En bref

Le cœur de l'app Mac est au niveau de l'Apple TV :
- même moteur torrent ;
- même règle « natif d'abord, VLC en dernier » ;
- même remux ;
- même reprise et mêmes filets de sécurité ;
- Atmos spatialisé ;
- HDR et Dolby Vision pris en charge par le système.

Le défilement et les changements de section sont rapides depuis 5.6.3 et 5.6.4.

Ce qui manque pour une grande app de streaming, ce sont surtout les **finitions propres au Mac** :
- l'écran qui ne doit pas s'éteindre pendant un film ;
- le plein écran, qui doit montrer toutes les cartes du lecteur ;
- les touches média et « À l'écoute » ;
- un repli VLC qui doit rester un vrai lecteur ;
- les téléchargements hors ligne.

Rien de tout cela n'est un gros chantier, sauf les téléchargements.

## Ce qui est déjà au niveau de l'Apple TV

- **Choix du lecteur identique.** Les règles de routage sont les mêmes que sur Apple TV. Le Mac ne bascule pas sur VLC pour des raisons plus faibles, et le même filet « rester natif » passe avant VLC.
- **Image et son.** AVKit gère l'EDR/HDR, le PiP et le plein écran. Atmos et l'audio spatial sont actifs sur chaque élément natif, y compris après une reconstruction. Le Dolby Vision est détecté correctement pour le Mac, et le réglage DV 8.1 existe.
- **Moteur torrent.** Même révision que sur tvOS, avec son profil réseau Mac. Le stockage limité (film plus gros que l'espace libre) utilise les mêmes constantes que l'Apple TV. Le ménage ne bloque jamais l'interface, ni le flux d'une autre fenêtre. La copie HLS du remux est bornée et effacée à l'arrêt.
- **Reprise et enchaînements.** La reprise et le démarrage en cours de film valent ceux de tvOS. L'épisode suivant libère la place de l'épisode fini, et la position est sauvegardée régulièrement.
- **Interface.** Le clavier et le pointeur de l'Accueil ne redessinent que ce qui change. La page titre est protégée par des vues comparables. Les images sont décodées à la taille affichée, hors du fil principal, et leurs caches sont bornés. La recherche attend la fin de la frappe et jette les réponses périmées. Le carrousel s'arrête quand personne ne le voit, et les pages cachées restent au repos.
- **Démarrage et repos.** Le lancement est léger, il n'y a aucune interrogation réseau en boucle au repos, et les fichiers temporaires sont nettoyés même après un plantage.

## Les points à corriger, par ordre d'importance

### Critique

**1. L'écran du Mac peut s'éteindre en plein film.**
- **Effet :** sur macOS, AVPlayer ne bloque pas la mise en veille de l'écran : le réglage par défaut est « non », contrairement à l'Apple TV et à l'iPhone. L'app ne l'active jamais.
- **Test réel sur ce Mac :** une vidéo jouée dans un AVPlayerView ne prend aucune assertion anti-veille. Avec le réglage activé, macOS en crée une (« PreventUserIdleDisplaySleep »).
- **Conséquence :** sans toucher le clavier ni le trackpad, l'écran baisse puis s'éteint au bout du délai de veille, très court sur batterie.
- **Correctif :** effort S.
  - `player.preventsDisplaySleepDuringVideoPlayback = true` sur le lecteur natif ;
  - une activité système pendant qu'un flux charge ou joue, pour éviter que le Mac ne s'endorme pendant un long chargement ;
  - une assertion équivalente pour le repli VLC.
- **Où :** `MacPlayerView.swift`, `attachPlayer` (vers la ligne 1355).

### Majeurs

**2. En plein écran, plusieurs éléments du lecteur restent cachés derrière la vidéo.**
- **Effet :** 5.6.4 a fait passer la carte d'attente et les sous-titres sur la vidéo. Restent dans la fenêtre d'origine, donc invisibles en plein écran :
  - la carte « Épisode suivant » : l'épisode suivant démarre seul, sans carte ni bouton Annuler ;
  - « Passer l'intro / le récap / le générique » ;
  - l'offre « Version plus légère » ;
  - le menu des sous-titres et le bouton Fermer ;
  - le message du stockage limité.
- **Correctif :** effort M. Les placer dans la même couche que la carte d'attente (`contentOverlayView`), en les laissant cliquables.
- **Où :** `MacPlayerView.swift`, lignes 73 à 490.

**3. Le repli VLC décode la vidéo sans la puce graphique.**
- **Effet :** chaque lecture VLC ajoute `:avcodec-hw=none`. Cette option servait à contourner un plantage de l'ancienne sortie OpenGL, mais la sortie utilisée maintenant d'abord gère les images 10 bits matérielles.
- **Conséquence :** les fichiers qui finissent sur VLC sont surtout de gros remux 4K dont l'audio est seulement DTS ou TrueHD. Ils sont décodés par le processeur : ventilateurs, batterie qui fond, images perdues sur les Mac Intel ou M1 de base. Le HDR est sans doute perdu aussi.
- **Correctif :** effort S. L'Apple TV décode avec la puce : faire pareil, en gardant le décodage logiciel seulement si VLC retombe sur la sortie OpenGL (vidéos 360°).
- **Où :** `MacVLCPlayerView.swift:393` et `:668`.

**4. Le repli VLC n'a pas le cache de 5 s de l'Apple TV.**
- **Effet :** VLC lit le torrent pendant qu'il se télécharge, avec son cache par défaut d'environ 1 s. Résultat : plus d'à-coups sur ces mêmes gros fichiers.
- **Correctif :** effort S. Reprendre les réglages `vlcTuningOptions` de l'Apple TV.

**5. Le repli VLC est un lecteur au rabais.**
- **Effet :** pas de plein écran (le lecteur AVKit est détruit au passage sur VLC), pas d'image dans l'image, et une barre de contrôle toujours affichée par-dessus le film. En plus, toute la vue est redessinée deux fois par seconde.
- **Correctif :** effort M à L.
  - une vraie fenêtre plein écran pour VLC ;
  - des contrôles qui se masquent tout seuls ;
  - une mise à jour seulement quand une valeur change.

**6. Touches média, AirPods et « À l'écoute » ne pilotent pas les films.**
- **Effet :** l'app n'utilise nulle part `MPNowPlayingInfoCenter` ni `MPRemoteCommandCenter` sur Mac.
  - Côté natif : le Centre de contrôle n'affiche ni titre ni image.
  - Côté VLC : la touche Lecture/Pause du clavier, les AirPods et le widget n'ont aucun effet. La touche peut même lancer Musique.
- **Correctif :** effort M.
  - donner le titre et l'affiche à l'élément AVPlayer, comme le fait déjà l'Apple TV ;
  - pour VLC, publier « À l'écoute » et brancher les commandes système.

**7. La position peut être perdue après un passage sur VLC, et ⌘Q ne la sauvegarde pas.**
- **Effet :** les deux lecteurs partagent un seul minuteur de sauvegarde. Après le repli, l'ancien lecteur natif continue de tourner et « consomme » les sauvegardes de VLC sans rien enregistrer. Une séance VLC peut donc ne jamais être sauvegardée.
- **Quitter l'app :** quitter (⌘Q) ou fermer la session pendant un film n'enregistre rien et n'arrête pas proprement le flux. L'app ne réagit pas à la fermeture.
- **Correctif :** effort S.
  - arrêter le minuteur natif au passage sur VLC ;
  - sauvegarder à la mise en pause ;
  - gérer la fermeture de l'app.

**8. Pas de téléchargements hors ligne sur Mac.**
- **Effet :** ils n'existent que sur Apple TV, pas sur Mac ni sur iPhone/iPad (CHANGELOG, « limites connues »). Sur un portable, c'est une fonction phare de Netflix ou de l'app Apple TV. C'est aussi un écart avec la règle « toutes les plateformes ».
- **Correctif :** effort L. Un vrai chantier : dossier propre à l'app, page Téléchargements, place disque comptée dans le stockage limité.

**9. L'Accueil recalcule toutes ses rangées à chaque passage.**
- **Effet :** les rangées contiennent des fonctions qui ne se comparent pas, et l'Accueil Mac n'est plus paresseux depuis 5.6.3. Chaque passage refait donc toutes les rangées, pas seulement celles à l'écran. Cela arrive au retour sur l'Accueil, au ⌘Tab et à chaque changement de bibliothèque (toutes les 30 s pendant un film).
- **Correctif :** effort M. Sur Apple TV, les rangées sont comparables et paresseuses : faire pareil. Gain à mesurer sur le banc.

**10. Sur la page d'un titre, des images sont floues sur écran Retina.**
- **Effet :** les affiches des titres liés, l'affiche principale et les photos du casting sont décodées environ 1,5 fois trop petites. Le réglage « largeur × 2 » vient de l'Apple TV ; un écran Retina proche des yeux en demande plus.
- **Correctif :** effort S. Calculer la taille à partir de la hauteur affichée et de l'échelle de l'écran, comme le fait déjà l'iPhone.

### Mineurs, regroupés

**Lecture**
- Le fichier partiel du torrent reste sur le disque après la fermeture, jusqu'au film suivant, comme sur iPhone. Avec « Version plus légère », l'ancienne et la nouvelle version peuvent coexister.
- Si le disque est plein, le flux s'arrête sans solution : pas de nettoyage automatique, pas d'offre plus légère, pas de « Vider le cache ».
- Le budget du stockage limité ignore l'espace « purgeable » de macOS, alors que le reste du code Mac le compte.
- L'écran de chargement est noir, sans titre ni image de fond.
- Rien n'avertit avant de streamer sur un partage de connexion iPhone.
- Le minuteur du lecteur s'arrête quand un menu est ouvert ou pendant le redimensionnement de la fenêtre.
- En PiP avec un MP4 direct, les sous-titres OpenSubtitles disparaissent.
- La durée n'est jamais transmise : « Reprendre » ne peut pas afficher le temps restant.
- Deux fenêtres peuvent lire en même temps, mais « Passer l'intro », « Épisode suivant » et la sauvegarde sont partagés.
- Le Dolby Vision 8.1 en « Automatique » retire la couche DV sur un écran SDR, alors que le Mac fait lui-même la conversion.
- Le réglage DV dit « Votre téléviseur » sur Mac.

**Interface et images**
- **Grilles Films, Séries, Tout voir, Recherche :**
  - pas de préchargement des affiches ;
  - la page suivante n'est demandée qu'à la toute dernière affiche (21 affiches à l'avance sur Apple TV) ;
  - une erreur réseau termine « Tout voir » sans message.
- **Pages et fenêtre :**
  - le redimensionnement de la fenêtre refait aussi la mise en page des pages cachées ;
  - les images de l'Accueil ne deviennent pas plus nettes quand la fenêtre grandit ou passe en plein écran ;
  - l'Accueil charge les images de toutes les rangées au lancement.
- **Images et mémoire :**
  - les fonds du carrousel sont préchargés en taille double ;
  - le cache d'images décodées (256 Mo) n'est jamais vidé quand le Mac manque de mémoire ;
  - les fonds en mosaïque ne sont pas écartés comme sur Apple TV.

**Fonctions absentes ou réduites sur Mac**
- Pas de filtre « Service » dans les grilles Films et Séries. Le catalogue d'un service reste accessible par la rangée Services.
- Pas de chansons de générique sur les pages titre.
- Les bandes-annonces s'ouvrent dans le navigateur.
- Les affiches des grilles n'ont pas de raccourci Lecture ni de navigation au clavier.
- VLC : pas de décalage des sous-titres ou de l'audio, pas de statistiques.
- Le code PIN parent n'est jamais redemandé après déverrouillage.
- L'Accueil ne se rafraîchit pas au retour sur l'app ou au réveil du Mac (l'Apple TV le fait).
- Pas de synchronisation Trakt au lancement.

### Notes

- **Notarisation :** la cible Mac n'a ni « hardened runtime » ni fichier de droits. Une version publique ne pourrait pas être notarisée.
- **Live Text :** AVPlayerView laisse l'analyse Live Text active sur chaque image en pause.
- **Minuteurs :** les minuteurs d'interface n'ont pas de tolérance, et celui du clavier PIN tourne toujours.
- **Matériel :** les fonctions réservées à l'Apple TV pour des raisons matérielles (Top Shelf…) sont des exceptions légitimes, pas des manques.
- **Constat réfuté :** « la recherche redessine les résultats à chaque touche ». Le second relecteur a montré que ce n'est pas le cas.
- **Point fort erroné :** un auditeur avait noté « la veille de l'écran n'est bloquée que pendant la lecture » comme point fort. C'est faux pour le lecteur natif : voir le point 1 et le test.

## Ce qui n'a pas pu être vérifié dans le code

Ces points demandent un vrai Mac et de vrais films :
- le rendu HDR et EDR sur écran XDR et sur moniteur HDR externe ;
- la qualité du Dolby Vision sur dalle SDR ;
- le coût réel du décodage logiciel VLC ;
- l'effet d'App Nap sur le téléchargement quand la fenêtre est cachée ;
- ce que VLC fait lui-même pour la veille de l'écran ;
- les vrais temps de lancement et la consommation d'énergie.

Le moteur PopcornTorrent est un paquet séparé : ses réglages internes n'ont pas été relus ici.

## Plan proposé

**Lot 1 : rapide, gros effet (une version 5.6.5).** Points 1, 2, 3, 4, 6 (côté natif) et 7, plus le rafraîchissement de l'Accueil au retour sur l'app. Ce sont surtout des corrections S, vérifiables sur le banc local et par les tests.

**Lot 2 : fluidité et netteté.** Points 9 et 10, plus les mineurs « Interface et images » : préchargement et pagination anticipée des grilles, images plus nettes, cache vidé quand la mémoire manque. À mesurer avant et après avec le banc de défilement.

**Lot 3 : fonctions.** Repli VLC complet (point 5, et la partie VLC du point 6), filtre Service, chansons de générique, bandes-annonces dans l'app, « Vider le cache ». Puis les téléchargements hors ligne (point 8), à faire sur Mac **et** iPhone/iPad.

## Suite : version 5.7.0

Les trois lots sont faits dans la 5.7.0 (détail dans le [CHANGELOG](../../CHANGELOG.md)) :
- **Point 1, critique :** corrigé et vérifié sur le banc local. macOS montre l'assertion « écran allumé » pendant la lecture, native comme VLC ; elle est rendue à la pause et à la fermeture.
- **Points 2 à 7 :** corrigés. Seule exception : l'image dans l'image du repli VLC, que le VLCKit du Mac ne propose pas.
- **Point 8 :** les téléchargements existent maintenant sur Mac, iPhone et iPad.
- **Points 9 et 10 :** corrigés. Le défilement a été mesuré égal ou un peu meilleur qu'en 5.6.4.
- **Mineurs :** presque tous corrigés.
  - En PiP sur un MP4 direct, les sous-titres téléchargés ne suivent toujours pas. Un message le dit maintenant.
  - Le lecteur reste une feuille sur la fenêtre.

**Méthode :** sept équipes ont travaillé en parallèle, chacune relue par un relecteur indépendant. Le tout fusionné a ensuite passé trois tours de relecture croisée, chaque constat contre-vérifié deux fois. Le troisième tour n'a trouvé que deux points mineurs.

**Reste à voir sur un vrai Mac, avec un vrai écran :**
- les clics sur les cartes en plein écran ;
- le plein écran du repli VLC ;
- les touches média ;
- un vrai téléchargement.

La notarisation n'est toujours pas possible : il faut le « hardened runtime » et un fichier de droits.
