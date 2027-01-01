// The words of the kit's own controls, in the language that the app is shown in (as on iOS, one of its localizations).
#import "Controls_Private.h"

enum { LANGUAGES = 6 };
static NSString *const languages[LANGUAGES] = {@"de", @"fr", @"es", @"it", @"nl", @"ja"};
static NSString *const words[][LANGUAGES + 1] = {
  {@"Done", @"Fertig", @"OK", @"OK", @"Fine", @"Gereed", @"完了"},
  {@"Cancel", @"Abbrechen", @"Annuler", @"Cancelar", @"Annulla", @"Annuleer", @"キャンセル"},
  {@"Edit", @"Bearbeiten", @"Modifier", @"Editar", @"Modifica", @"Wijzig", @"編集"},
  {@"Save", @"Sichern", @"Enregistrer", @"Guardar", @"Salva", @"Bewaar", @"保存"},
  {@"Add", @"Hinzufügen", @"Ajouter", @"Añadir", @"Aggiungi", @"Voeg toe", @"追加"},
  {@"Undo", @"Widerrufen", @"Annuler", @"Deshacer", @"Annulla", @"Herstel", @"取り消す"},
  {@"Redo", @"Wiederholen", @"Rétablir", @"Rehacer", @"Ripristina", @"Opnieuw", @"やり直す"},
  {@"Search", @"Suchen", @"Rechercher", @"Buscar", @"Cerca", @"Zoek", @"検索"},
  {@"Delete", @"Löschen", @"Supprimer", @"Eliminar", @"Elimina", @"Verwijder", @"削除"},
  {@"Copy", @"Kopieren", @"Copier", @"Copiar", @"Copia", @"Kopieer", @"コピー"},
  {@"Cut", @"Ausschneiden", @"Couper", @"Cortar", @"Taglia", @"Knip", @"カット"},
  {@"Paste", @"Einsetzen", @"Coller", @"Pegar", @"Incolla", @"Plak", @"ペースト"},
  {@"Select", @"Auswählen", @"Sélectionner", @"Seleccionar", @"Seleziona", @"Selecteer", @"選択"},
  {@"Select All", @"Alles auswählen", @"Tout sélectionner", @"Seleccionar todo", @"Seleziona tutto", @"Selecteer alles",
   @"すべてを選択"},
  {@"Bold", @"Fett", @"Gras", @"Negrita", @"Grassetto", @"Vet", @"太字"},
  {@"Italic", @"Kursiv", @"Italique", @"Cursiva", @"Corsivo", @"Cursief", @"斜体"},
  {@"Underline", @"Unterstrichen", @"Souligné", @"Subrayado", @"Sottolineato", @"Onderstreept", @"下線"},
  {@"Strikethrough", @"Durchgestrichen", @"Barré", @"Tachado", @"Barrato", @"Doorgestreept", @"取り消し線"},
  {@"Format", @"Format", @"Format", @"Formato", @"Formato", @"Opmaak", @"フォーマット"},
  {@"Choose Font", @"Schrift wählen", @"Choisir une police", @"Seleccionar tipo de letra", @"Scegli font", @"Kies lettertype", @"フォントを選択"},
  {@"Font", @"Schrift", @"Police", @"Tipo de letra", @"Font", @"Lettertype", @"フォント"},
  {@"Font Size", @"Schriftgröße", @"Taille de police", @"Tamaño de letra", @"Dimensione font", @"Lettergrootte", @"フォントサイズ"},
  {@"Line Height", @"Zeilenhöhe", @"Hauteur de ligne", @"Altura de línea", @"Altezza riga", @"Regelhoogte", @"行の高さ"},
  {@"Indentation", @"Einzug", @"Retrait", @"Sangría", @"Rientro", @"Inspringing", @"インデント"},
  {@"Text Color", @"Textfarbe", @"Couleur du texte", @"Color del texto", @"Colore testo", @"Tekstkleur", @"テキストの色"},
  {@"Clear text", @"Text löschen", @"Effacer le texte", @"Borrar texto", @"Cancella testo", @"Wis tekst", @"テキストを消去"},
  {@"Back", @"Zurück", @"Retour", @"Atrás", @"Indietro", @"Terug", @"戻る"},
  {@"Customize Toolbar", @"Symbolleiste anpassen", @"Personnaliser la barre d’outils", @"Personalizar la barra de herramientas",
   @"Personalizza barra degli strumenti", @"Pas knoppenbalk aan", @"ツールバーをカスタマイズ"},
  {@"Reset", @"Zurücksetzen", @"Réinitialiser", @"Restablecer", @"Ripristina", @"Herstel", @"リセット"},
  {@"More", @"Mehr", @"Plus", @"Más", @"Altro", @"Meer", @"その他"},
  {@"Close", @"Schließen", @"Fermer", @"Cerrar", @"Chiudi", @"Sluit", @"閉じる"},
  {@"Rename", @"Umbenennen", @"Renommer", @"Cambiar nombre", @"Rinomina", @"Wijzig naam", @"名称変更"},
  {@"Duplicate", @"Duplizieren", @"Dupliquer", @"Duplicar", @"Duplica", @"Dupliceer", @"複製"},
  {@"Create Document", @"Dokument erstellen", @"Créer un document", @"Crear documento", @"Crea documento", @"Maak document", @"書類を作成"},
  {@"Share", @"Teilen", @"Partager", @"Compartir", @"Condividi", @"Deel", @"共有"},
  {@"Reply", @"Antworten", @"Répondre", @"Responder", @"Rispondi", @"Antwoord", @"返信"},
  {@"Refresh", @"Aktualisieren", @"Actualiser", @"Actualizar", @"Aggiorna", @"Vernieuw", @"更新"},
  {@"Stop", @"Stopp", @"Arrêter", @"Detener", @"Interrompi", @"Stop", @"停止"},
  {@"Camera", @"Kamera", @"Appareil photo", @"Cámara", @"Fotocamera", @"Camera", @"カメラ"},
  {@"Bookmarks", @"Lesezeichen", @"Signets", @"Marcadores", @"Segnalibri", @"Bladwijzers", @"ブックマーク"},
  {@"Favorites", @"Favoriten", @"Favoris", @"Favoritos", @"Preferiti", @"Favorieten", @"よく使う項目"},
  {@"Contacts", @"Kontakte", @"Contacts", @"Contactos", @"Contatti", @"Contacten", @"連絡先"},
  {@"History", @"Verlauf", @"Historique", @"Historial", @"Cronologia", @"Geschiedenis", @"履歴"},
  {@"Password", @"Passwort", @"Mot de passe", @"Contraseña", @"Password", @"Wachtwoord", @"パスワード"},
  {@"Time", @"Uhrzeit", @"Heure", @"Hora", @"Ora", @"Tijd", @"時刻"},
  {@"Previous Month", @"Vorheriger Monat", @"Mois précédent", @"Mes anterior", @"Mese precedente", @"Vorige maand",
   @"前の月"},
  {@"Next Month", @"Nächster Monat", @"Mois suivant", @"Mes siguiente", @"Mese successivo", @"Volgende maand", @"次の月"},
};

NSString *apx_kit_string(NSString *english) {
  static int language = -2;
  if (language == -2) {
    language = -1;
    NSString *code =
        [NSBundle.mainBundle.preferredLocalizations.firstObject componentsSeparatedByString:@"-"].firstObject;
    for (int i = 0; i < LANGUAGES; i++)
      if ([[code componentsSeparatedByString:@"_"].firstObject isEqualToString:languages[i]]) language = i;
  }
  if (language < 0 || !english) return english;
  for (NSUInteger i = 0; i < sizeof words / sizeof *words; i++)
    if ([words[i][0] isEqualToString:english]) return words[i][language + 1];
  return english;
}
