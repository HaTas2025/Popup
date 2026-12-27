# Popup

Eine schmale Fensterliste für macOS. Sie zeigt die Titel aller offenen Fenster untereinander und rollt auf, sobald der Mauszeiger darübergeht.

*A tiny macOS window list: click to raise a window, keep ranked windows in front, minimize everything else, close several at once. UI and docs are in German.*

## Was Popup kann

- **Klick** holt ein Fenster nach vorne, ein **zweiter Klick** legt es zurück.
- **Oben halten:** Fenster mit der Stecknadel anheften oder nach oben ziehen. Die Reihenfolge ist der Rang.
- **Pfeil-Knopf:** minimiert alle Fenster ohne Rang, ein zweiter Klick holt sie zurück.
- **Mehrere schließen:** Kästchen ankreuzen, dann auf die rote Zeile klicken, eines darauf ziehen oder aus Popup herausziehen.
- **Systemanfragen** (Freigaben, Passwortdialoge) werden rot oben angezeigt und nach vorne geholt. Geklickt wird weiterhin im Originaldialog.

## Grenzen

- macOS lässt keine App fremde Fenster dauerhaft obenauf halten. Popup holt angeheftete Fenster wieder nach vorne, **dabei wechselt auch der Tastaturfokus** dorthin. Mit dem Pause-Knopf lässt sich das abschalten.
- Popup sieht nur Fenster auf dem aktuellen Schreibtisch.
- Die Anzeige von Systemanfragen ist noch nicht mit allen Dialogarten erprobt.
- Manche Programme schließen Fenster ohne Rückfrage.
- Entwickelt und ausprobiert unter macOS 27.3 (Apple Silicon). Popup nutzt die nicht öffentliche Funktion `_AXUIElementGetWindow`, ein macOS-Update kann es daher brechen.

## Bauen

Benötigt die Xcode-Befehlszeilenwerkzeuge (`xcode-select --install`).

```sh
git clone https://github.com/HaTas2025/Popup.git
cd Popup
sh build.sh ~/Applications
open ~/Applications/Popup.app
```

Danach Popup in den Systemeinstellungen unter Datenschutz & Sicherheit den Zugriff zur Steuerung des Macs erlauben (Bedienungshilfen, unter macOS 27 „Umgehen von Schutzfunktionen“). Das ist ein weitreichendes Recht: Lies den Code, bevor du es vergibst.

### Eigenes Zertifikat (empfohlen)

Ohne Zertifikat muss die Erlaubnis nach jedem Neubau neu gesetzt werden. Abhilfe: In der Schlüsselbundverwaltung über den Zertifikatsassistenten ein selbst signiertes Zertifikat mit dem Namen **Popup Signatur** und dem Typ **Code-Signatur** anlegen. `build.sh` verwendet es automatisch. Fragt macOS beim Signieren nach, „Erlauben“ wählen, nicht „Immer erlauben“.

## Datenschutz

Popup baut keine Netzverbindung auf und speichert keine Fenstertitel.

## Lizenz

[MIT](LICENSE)

---

Ein Werkzeug von [run24ai.de](https://run24ai.de)
