# BrewUpdater

Kevyt Swift/macOS-valikkorivisovellus, joka tarkistaa Homebrew-päivitykset kuuden tunnin välein. Tarkistus tehdään käynnistyksessä, jos edellisestä tarkistuksesta on vähintään kuusi tuntia, sekä heräämisen jälkeen seuraavalla minuutilla. Koneen ollessa sammutettuna päivityksiä ei ajeta.

## Käyttöönotto

Tarvitset Homebrewn ja Applen komentorivityökalut (Swift-kääntäjä).

```sh
zsh scripts/install.sh
```

Asennus rakentaa sovelluksen kansioon `~/Applications` ja lisää kirjautumisessa käynnistyvän LaunchAgentin. Valikkoriville ilmestyy paketti-ikoni. Ensimmäisellä päivityskerralla macOS voi pyytää lupaa ohjata Terminalia. Salli lupa, jotta automaattinen ajo toimii. Päivitys avaa Terminal-ikkunan myös automaattisessa ajossa.

Pelkkä rakentaminen ilman asennusta: `zsh scripts/build.sh`. Sovellus löytyy polusta `build/BrewUpdater.app`.

## Päivityssäännöt

- Tavalliset numeeriset formula-versiot, joiden pääversio pysyy samana ja on vähintään 1, päivitetään automaattisesti. Myös Homebrewn `_revision` hyväksytään.
- Pääversion vaihdot, 0.x-versiot, esiversiot ja muut epäselvät versiot odottavat käyttäjää. Versio ei takaa yhteensopivuutta: myös pieni julkaisu voi muuttaa toimintaa.
- Cask-sovellukset odottavat käyttäjää. Homebrewn oletuksena ohittamia itse päivittyviä tai `latest`-sovelluksia ei pakoteta listaan.
- Lukittuja paketteja ei avata eikä päivitetä.
- Homebrew voi päivittää myös riippuvuuksia ja riippuvaisia paketteja. Siksi kaikki pienet formula-päivitykset odottavat, jos yksikin lukitsematon formula tarvitsee suuren tai epäselvän päivityksen. Näin odottavaa suurta päivitystä ei ajeta riippuvuuden kautta. Uudet riippuvuudet voidaan asentaa normaalisti.
- Versiot tarkistetaan uudelleen Terminalissa juuri ennen päivitystä. Samanaikaiset tämän sovelluksen päivitysajot estetään tiedostolukolla. Muita Homebrew-käyttöliittymiä tai käsin tehtyjä ajoja lukko ei estä.

Klikkaa ikonia nähdäksesi paketit ja versiot. Numero kertoo odottavien päivitysten määrän. Valikossa näkyvät automaattisen tarkistuksen väli sekä viimeisimmän onnistuneen tarkistuksen päivämäärä ja kellonaika. Epäonnistunut tarkistus ei muuta tätä aikaa. `Päivitä kaikki…` kysyy vahvistuksen ja ajaa `brew upgrade` Terminalissa. `Keskeytä automaattiset päivitykset` säilyttää kuuden tunnin välein tehtävät tarkistukset. Suurista muutoksista ilmoitetaan ikonissa ja avautuvassa valikossa; erillistä macOS-banneria ei lähetetä.

Tarkistukset ajetaan taustalla, varsinaiset päivitykset Terminalissa. Epäonnistunutta tarkistusta yritetään uudelleen tunnin kuluttua. Päivitysvirheen tiedot näkyvät Terminalissa; seuraava automaattinen yritys tehdään seuraavassa kuuden tunnin välein tehtävässä tarkistuksessa. Päivityksiä ei voi perua sovelluksesta.

## Poistaminen

```sh
launchctl bootout "gui/$(id -u)/fi.local.BrewUpdater"
rm -rf "$HOME/Applications/BrewUpdater.app"
rm -f "$HOME/Library/LaunchAgents/fi.local.BrewUpdater.plist"
```

Asetukset jäävät käyttäjän oletusasetuksiin (`fi.local.BrewUpdater`) ja ajolukko sekä virkistysmerkki kansioon `~/Library/Application Support/BrewUpdater`.

Homebrewn komentojen viite: https://docs.brew.sh/Manpage

## Päätesyöte ja allekirjoitus

Interaktiiviset Homebrew-komennot käynnistetään samassa etualan prosessiryhmässä kuin Terminalissa ajettava sovellus, jotta myös salasana- ja vahvistuskysymykset voivat lukea syötettä. Rakentaminen ei päivitä jo asennettua sovellusta: aja `zsh scripts/install.sh`, jotta korjaukset tulevat käyttöön.

Build käyttää pahkan Apple Development -varmennetta. Muun allekirjoitusvarmenteen voi valita ympäristömuuttujalla `CODE_SIGN_IDENTITY`. Varmenteen puuttuminen keskeyttää buildin. Ensimmäinen siirtyminen vanhasta ad hoc -allekirjoituksesta voi vaatia Terminalin ohjausluvan uudelleen.
