// Every text of the library in all languages of the app. A test checks that no language misses one.
// Leave room for longer texts: French and Spanish need about a third more space than English.
export const texts = {
  en: {
    title: 'VHS Library', back: 'Editor and Recorder', open: 'Open Video', tidy: 'Tidy Up', cover: 'Design Cover',
    soundsOn: 'Turn sound on', soundsOff: 'Turn sound off', prev: 'Previous shelf', next: 'Next shelf',
    shelfOf: (i, n) => `Shelf ${i} of ${n}`, oneShelf: '1 shelf', add: 'Add Shelf', remove: 'Remove this shelf',
    rewind: 'Rewind', forward: 'Fast-forward', rewindKey: 'Rewind, or 10 seconds back with the left arrow key', forwardKey: 'Fast-forward, or 10 seconds on with the right arrow key',
    play: 'Play', pause: 'Pause', playPause: 'Play and pause (space bar)', eject: 'Eject', full: 'Full Screen', curve: 'Curvature', room: 'Back to the Room',
    leaveFull: 'Leave full screen (F or Esc)', choose: 'Choose Videos …', chooseMore: 'MP4, MOV or M4V. Tapeglow works with a copy.',
    auto: 'Full screen by itself', autoMore: 'Slowly zooms in after you insert a tape', plaque: 'Plaque text', plaqueHint: 'Your label', plaqueEmpty: 'Click to label',
    scene: 'Shelf with VHS tapes, a VCR and a tube television', loading: 'Filling the shelves …', failed: 'The library can’t be displayed on this Mac.',
    first: 'My Collection', hintDrag: 'Drag a tape off the shelf with the mouse', hintEmpty: 'Your shelf is still empty. Add your first video.',
    hintDeck: 'Let go and the VCR pulls it in', hintSlot: 'Let go and it is back on the shelf', hintHeld: 'Drag it to the VCR or simply drop it',
    hintBusy: 'The VCR is working …', hintOut: 'Pull the tape out of the VCR', hintInsert: 'Pick up a tape and put it into the VCR', hintCover: 'Click the tape whose cover you want to design',
    opening: t => `Opening “${t}”`, adding: t => `Adding “${t}” to the shelf`, copying: p => `Copying the video into your collection: ${p} %`, drop: 'Let go to open the video in the library',
    tipPlay: 'Watch in full screen', tipPlaque: 'Label the plaque', tipShelf: 'Drag to turn the shelf',
    needShelf: 'Use “Add Shelf” to get a second one to turn to', shelfLimit: 'There is no room for more shelves', noRoom: 'The other shelves don’t have enough room for these tapes',
    removed: n => n ? `Shelf removed. ${n == 1 ? 'One tape has' : n + ' tapes have'} moved.` : 'Shelf removed.', undo: 'Undo', again: 'Please try again in a moment',
    broken: t => `“${t}” can’t be played`, insert: 'Insert into the VCR', design: 'Design cover …', edit: 'Show in editor', home: 'Put back on the shelf',
    insertTape: t => `Insert ${t}`, noTape: 'NO TAPE', skip: 'S', minutes: n => `${n} min`, seconds: n => `${n} sec`, tapeHours: n => `Video cassette, ${n} hours`, recorded: 'From your own collection.',
    designing: t => `Cover for “${t}”`, front: 'Front', spine: 'Spine', rear: 'Back', whole: 'All', move: 'Move', pen: 'Pen', eraser: 'Eraser', text: 'Text', image: 'Image',
    redo: 'Redo', reset: 'Start Over', cancel: 'Cancel', done: 'Done', style: 'Cover', stylePicture: 'Picture', styleLabel: 'Label', stylePlain: 'Plain', color: 'Color', ownColor: 'Choose a color', width: 'Thickness', showTitle: 'Show title',
    place: 'Place on', bigger: 'Larger', smaller: 'Smaller', turn: 'Turn', mirror: 'Mirror', toFront: 'Bring to front', toBack: 'Send to back', delete: 'Delete', font: 'Typeface', write: 'Write something', badImage: 'This image can’t be used. JPG and PNG work best.',
    helpMove: 'Click a picture or a text to move, resize or turn it. Images can also be dropped here.', helpPen: 'Draw and write on the cover.', helpEraser: 'Removes only what you have drawn.',
  },
  de: {
    title: 'VHS-Bibliothek', back: 'Editor und Aufnahme', open: 'Video öffnen', tidy: 'Aufräumen', cover: 'Einband gestalten',
    soundsOn: 'Ton einschalten', soundsOff: 'Ton ausschalten', prev: 'Voriges Regal', next: 'Nächstes Regal',
    shelfOf: (i, n) => `Regal ${i} von ${n}`, oneShelf: '1 Regal', add: 'Regal hinzufügen', remove: 'Dieses Regal entfernen',
    rewind: 'Zurückspulen', forward: 'Vorspulen', rewindKey: 'Zurückspulen, 10 Sekunden zurück mit Pfeil links', forwardKey: 'Vorspulen, 10 Sekunden vor mit Pfeil rechts',
    play: 'Wiedergabe', pause: 'Pause', playPause: 'Wiedergabe und Pause (Leertaste)', eject: 'Auswerfen', full: 'Vollbild', curve: 'Wölbung', room: 'Zurück ins Zimmer',
    leaveFull: 'Vollbild beenden (F oder Esc)', choose: 'Videos wählen …', chooseMore: 'MP4, MOV oder M4V. Tapeglow arbeitet mit einer Kopie.',
    auto: 'Automatisch ins Vollbild', autoMore: 'Zoomt nach dem Einlegen langsam heran', plaque: 'Beschriftung der Plakette', plaqueHint: 'Beschriftung', plaqueEmpty: 'Hier beschriften',
    scene: 'Regal mit VHS-Kassetten, Videorekorder und Röhrenfernseher', loading: 'Das Regal wird eingeräumt …', failed: 'Die Bibliothek lässt sich auf diesem Mac nicht anzeigen.',
    first: 'Meine Sammlung', hintDrag: 'Zieh eine Kassette mit der Maus aus dem Regal', hintEmpty: 'Dein Regal ist noch leer. Füge dein erstes Video hinzu.',
    hintDeck: 'Loslassen, dann zieht der Rekorder sie ein', hintSlot: 'Loslassen, dann steht sie wieder im Regal', hintHeld: 'Zum Rekorder ziehen oder einfach fallen lassen',
    hintBusy: 'Der Rekorder arbeitet …', hintOut: 'Kassette aus dem Rekorder ziehen', hintInsert: 'Heb eine Kassette auf und steck sie in den Rekorder', hintCover: 'Klick auf die Kassette, deren Einband du gestalten möchtest',
    opening: t => `„${t}“ wird geöffnet`, adding: t => `„${t}“ kommt ins Regal`, copying: p => `Das Video wird in deine Sammlung kopiert: ${p} %`, drop: 'Loslassen, um das Video in der Bibliothek zu öffnen',
    tipPlay: 'Im Vollbild ansehen', tipPlaque: 'Plakette beschriften', tipShelf: 'Ziehen dreht das Regal',
    needShelf: 'Mit „Regal hinzufügen“ bekommst du ein zweites zum Drehen', shelfLimit: 'Mehr Regale passen nicht ins Zimmer', noRoom: 'In den anderen Regalen ist nicht genug Platz für diese Kassetten',
    removed: n => n ? `Regal entfernt. ${n == 1 ? 'Eine Kassette ist' : n + ' Kassetten sind'} umgezogen.` : 'Regal entfernt.', undo: 'Rückgängig', again: 'Gleich noch einmal versuchen',
    broken: t => `„${t}“ lässt sich nicht abspielen`, insert: 'In den Rekorder stecken', design: 'Einband gestalten …', edit: 'Im Editor zeigen', home: 'Zurück ins Regal stellen',
    insertTape: t => `${t} einlegen`, noTape: 'KEINE KASSETTE', skip: 'S', minutes: n => `${n} Min.`, seconds: n => `${n} Sek.`, tapeHours: n => `Videokassette, ${n} Stunden`, recorded: 'Aus deiner eigenen Sammlung.',
    designing: t => `Einband für „${t}“`, front: 'Vorderseite', spine: 'Rücken', rear: 'Rückseite', whole: 'Alles', move: 'Bewegen', pen: 'Stift', eraser: 'Radierer', text: 'Text', image: 'Bild',
    redo: 'Wiederholen', reset: 'Neu anfangen', cancel: 'Abbrechen', done: 'Fertig', style: 'Einband', stylePicture: 'Filmbild', styleLabel: 'Etikett', stylePlain: 'Einfarbig', color: 'Farbe', ownColor: 'Farbe wählen', width: 'Strichstärke', showTitle: 'Titel zeigen',
    place: 'Platz', bigger: 'Größer', smaller: 'Kleiner', turn: 'Drehen', mirror: 'Spiegeln', toFront: 'Nach vorn', toBack: 'Nach hinten', delete: 'Löschen', font: 'Schrift', write: 'Schreib etwas', badImage: 'Dieses Bild lässt sich nicht verwenden. Am besten klappen JPG und PNG.',
    helpMove: 'Klick auf ein Bild oder einen Text, um ihn zu bewegen, zu vergrößern oder zu drehen. Bilder kannst du auch hierher ziehen.', helpPen: 'Male und schreibe auf den Einband.', helpEraser: 'Entfernt nur, was du gemalt hast.',
  },
  fr: {
    title: 'Vidéothèque VHS', back: 'Éditeur et enregistrement', open: 'Ouvrir une vidéo', tidy: 'Ranger', cover: 'Créer une jaquette',
    soundsOn: 'Activer le son', soundsOff: 'Couper le son', prev: 'Étagère précédente', next: 'Étagère suivante',
    shelfOf: (i, n) => `Étagère ${i} sur ${n}`, oneShelf: '1 étagère', add: 'Ajouter une étagère', remove: 'Supprimer cette étagère',
    rewind: 'Rembobiner', forward: 'Avance rapide', rewindKey: 'Rembobiner, ou reculer de 10 secondes avec la flèche gauche', forwardKey: 'Avance rapide, ou avancer de 10 secondes avec la flèche droite',
    play: 'Lecture', pause: 'Pause', playPause: 'Lecture et pause (barre d’espace)', eject: 'Éjecter', full: 'Plein écran', curve: 'Courbure', room: 'Retour dans la pièce',
    leaveFull: 'Quitter le plein écran (F ou Échap)', choose: 'Choisir des vidéos…', chooseMore: 'MP4, MOV ou M4V. Tapeglow travaille avec une copie.',
    auto: 'Plein écran automatique', autoMore: 'Zoome lentement après l’insertion d’une cassette', plaque: 'Texte de la plaque', plaqueHint: 'Votre texte', plaqueEmpty: 'Écrire ici',
    scene: 'Étagère de cassettes VHS, magnétoscope et téléviseur à tube', loading: 'Les étagères se remplissent…', failed: 'La vidéothèque ne peut pas s’afficher sur ce Mac.',
    first: 'Ma collection', hintDrag: 'Avec la souris, tirez une cassette de l’étagère', hintEmpty: 'Votre étagère est encore vide. Ajoutez votre première vidéo.',
    hintDeck: 'Relâchez et le magnétoscope l’avale', hintSlot: 'Relâchez et elle retourne sur l’étagère', hintHeld: 'Glissez-la vers le magnétoscope ou laissez-la tomber',
    hintBusy: 'Le magnétoscope travaille…', hintOut: 'Retirez la cassette du magnétoscope', hintInsert: 'Prenez une cassette et insérez-la dans le magnétoscope', hintCover: 'Cliquez sur la cassette dont vous voulez créer la jaquette',
    opening: t => `Ouverture de « ${t} »`, adding: t => `« ${t} » rejoint l’étagère`, copying: p => `Copie de la vidéo dans votre collection : ${p} %`, drop: 'Relâchez pour ouvrir la vidéo dans la vidéothèque',
    tipPlay: 'Regarder en plein écran', tipPlaque: 'Écrire sur la plaque', tipShelf: 'Faites glisser pour tourner l’étagère',
    needShelf: 'Avec « Ajouter une étagère », vous en aurez une deuxième à faire tourner', shelfLimit: 'Il n’y a plus de place pour d’autres étagères', noRoom: 'Les autres étagères n’ont pas assez de place pour ces cassettes',
    removed: n => n ? `Étagère supprimée. ${n == 1 ? 'Une cassette a été déplacée.' : n + ' cassettes ont été déplacées.'}` : 'Étagère supprimée.', undo: 'Annuler', again: 'Réessayez dans un instant',
    broken: t => `Impossible de lire « ${t} »`, insert: 'Insérer dans le magnétoscope', design: 'Créer une jaquette…', edit: 'Afficher dans l’éditeur', home: 'Remettre sur l’étagère',
    insertTape: t => `Insérer ${t}`, noTape: 'PAS DE CASSETTE', skip: 'S', minutes: n => `${n} min`, seconds: n => `${n} s`, tapeHours: n => `Cassette vidéo, ${n} heures`, recorded: 'De votre propre collection.',
    designing: t => `Jaquette de « ${t} »`, front: 'Recto', spine: 'Tranche', rear: 'Verso', whole: 'Tout', move: 'Déplacer', pen: 'Stylo', eraser: 'Gomme', text: 'Texte', image: 'Image',
    redo: 'Rétablir', reset: 'Recommencer', cancel: 'Annuler', done: 'Terminé', style: 'Jaquette', stylePicture: 'Image du film', styleLabel: 'Étiquette', stylePlain: 'Unie', color: 'Couleur', ownColor: 'Choisir une couleur', width: 'Épaisseur', showTitle: 'Afficher le titre',
    place: 'Placer sur', bigger: 'Agrandir', smaller: 'Réduire', turn: 'Tourner', mirror: 'Inverser', toFront: 'Mettre devant', toBack: 'Mettre derrière', delete: 'Supprimer', font: 'Police', write: 'Écrivez quelque chose', badImage: 'Cette image est inutilisable. Préférez un fichier JPG ou PNG.',
    helpMove: 'Cliquez sur une image ou un texte pour le déplacer, l’agrandir ou le tourner. Vous pouvez aussi déposer des images ici.', helpPen: 'Dessinez et écrivez sur la jaquette.', helpEraser: 'Efface seulement ce que vous avez dessiné.',
  },
  es: {
    title: 'Videoteca VHS', back: 'Editor y grabación', open: 'Abrir vídeo', tidy: 'Ordenar', cover: 'Diseñar carátula',
    soundsOn: 'Activar el sonido', soundsOff: 'Silenciar', prev: 'Estantería anterior', next: 'Estantería siguiente',
    shelfOf: (i, n) => `Estantería ${i} de ${n}`, oneShelf: '1 estantería', add: 'Añadir estantería', remove: 'Eliminar esta estantería',
    rewind: 'Rebobinar', forward: 'Avance rápido', rewindKey: 'Rebobinar, o 10 segundos atrás con la flecha izquierda', forwardKey: 'Avance rápido, o 10 segundos adelante con la flecha derecha',
    play: 'Reproducir', pause: 'Pausa', playPause: 'Reproducir y pausar (barra espaciadora)', eject: 'Expulsar', full: 'Pantalla completa', curve: 'Curvatura', room: 'Volver a la habitación',
    leaveFull: 'Salir de la pantalla completa (F o Esc)', choose: 'Elegir vídeos…', chooseMore: 'MP4, MOV o M4V. Tapeglow trabaja con una copia.',
    auto: 'Pantalla completa automática', autoMore: 'Se acerca despacio tras meter una cinta', plaque: 'Texto de la placa', plaqueHint: 'Tu texto', plaqueEmpty: 'Escribe aquí',
    scene: 'Estantería con cintas VHS, reproductor VHS y televisor de tubo', loading: 'Llenando las estanterías…', failed: 'La videoteca no se puede mostrar en este Mac.',
    first: 'Mi colección', hintDrag: 'Saca una cinta de la estantería con el ratón', hintEmpty: 'Tu estantería aún está vacía. Añade tu primer vídeo.',
    hintDeck: 'Suelta y el reproductor se la traga', hintSlot: 'Suelta y vuelve a la estantería', hintHeld: 'Llévala al reproductor o déjala caer',
    hintBusy: 'El reproductor está trabajando…', hintOut: 'Saca la cinta del reproductor', hintInsert: 'Coge una cinta y métela en el reproductor', hintCover: 'Haz clic en la cinta cuya carátula quieres diseñar',
    opening: t => `Abriendo «${t}»`, adding: t => `«${t}» llega a la estantería`, copying: p => `Copiando el vídeo a tu colección: ${p} %`, drop: 'Suelta para abrir el vídeo en la videoteca',
    tipPlay: 'Ver a pantalla completa', tipPlaque: 'Escribir en la placa', tipShelf: 'Arrastra para girar la estantería',
    needShelf: 'Con «Añadir estantería» tendrás una segunda para girar', shelfLimit: 'No caben más estanterías', noRoom: 'En las otras estanterías no hay sitio para estas cintas',
    removed: n => n ? `Estantería eliminada. ${n == 1 ? 'Se ha movido una cinta.' : 'Se han movido ' + n + ' cintas.'}` : 'Estantería eliminada.', undo: 'Deshacer', again: 'Inténtalo de nuevo en un momento',
    broken: t => `«${t}» no se puede reproducir`, insert: 'Meter en el reproductor', design: 'Diseñar carátula…', edit: 'Mostrar en el editor', home: 'Devolver a la estantería',
    insertTape: t => `Meter ${t}`, noTape: 'SIN CINTA', skip: 'S', minutes: n => `${n} min`, seconds: n => `${n} s`, tapeHours: n => `Cinta de vídeo, ${n} horas`, recorded: 'De tu propia colección.',
    designing: t => `Carátula de «${t}»`, front: 'Frente', spine: 'Lomo', rear: 'Reverso', whole: 'Todo', move: 'Mover', pen: 'Lápiz', eraser: 'Goma', text: 'Texto', image: 'Imagen',
    redo: 'Rehacer', reset: 'Empezar de nuevo', cancel: 'Cancelar', done: 'Listo', style: 'Carátula', stylePicture: 'Imagen', styleLabel: 'Etiqueta', stylePlain: 'Lisa', color: 'Color', ownColor: 'Elegir un color', width: 'Grosor', showTitle: 'Mostrar título',
    place: 'Colocar en', bigger: 'Más grande', smaller: 'Más pequeño', turn: 'Girar', mirror: 'Reflejar', toFront: 'Traer al frente', toBack: 'Enviar atrás', delete: 'Eliminar', font: 'Letra', write: 'Escribe algo', badImage: 'Esta imagen no se puede usar. Lo mejor es JPG o PNG.',
    helpMove: 'Haz clic en una imagen o un texto para moverlo, cambiar su tamaño o girarlo. También puedes soltar imágenes aquí.', helpPen: 'Dibuja y escribe en la carátula.', helpEraser: 'Borra solo lo que has dibujado.',
  },
};

let language = 'en';
export function use(name) {
  language = texts[name] ? name : 'en';
  document.documentElement.lang = language;
  document.title = tr('title');
  for (const e of document.querySelectorAll('[data-t]')) e.textContent = tr(e.dataset.t);
  for (const e of document.querySelectorAll('[data-label]')) {
    e.title = tr(e.dataset.label);
    e.setAttribute('aria-label', e.title);
  }
}
export const tr = (key, ...values) => {
  const text = texts[language][key];
  return typeof text === 'function' ? text(...values) : text;
};
