# BrewUpdater

Kevyt Swift/macOS-valikkorivisovellus, joka tarkistaa Homebrew-päivitykset kuuden tunnin välein. Käynnistyksessä lista tarkistetaan aina; jos ajastettu tarkistus ei vielä ole erääntynyt, käynnistystarkistus ei aloita automaattista päivitysajoa. Heräämisen jälkeen erääntynyt tarkistus tehdään seuraavalla ajastimen kierroksella. Koneen ollessa sammutettuna päivityksiä ei ajeta.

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

Klikkaa ikonia nähdäksesi paketit ja versiot. Numero kertoo seurattavien päivitysten määrän ilman ohitettuja paketteja. Valikossa näkyvät automaattisen tarkistuksen väli sekä viimeisimmän onnistuneen tarkistuksen päivämäärä ja kellonaika. Epäonnistunut tarkistus ei muuta tätä aikaa. `Päivitä kaikki…` kysyy vahvistuksen ja ajaa seurattavien, lukitsemattomien pakettien `brew upgrade --formula/--cask nimi` -komennot peräkkäin Terminalissa. Ensimmäinen virhe pysäyttää ajon. `Keskeytä automaattiset päivitykset` säilyttää kuuden tunnin välein tehtävät tarkistukset. Suurista muutoksista ilmoitetaan ikonissa ja avautuvassa valikossa; erillistä macOS-banneria ei lähetetä.

Tarkistukset ajetaan taustalla, varsinaiset päivitykset Terminalissa. Epäonnistunutta tarkistusta yritetään uudelleen tunnin kuluttua. Päivitysvirheen tiedot näkyvät Terminalissa; seuraava automaattinen yritys tehdään seuraavassa kuuden tunnin välein tehtävässä tarkistuksessa. Päivityksiä ei voi perua sovelluksesta.

## Pakettien värit ja ChatGPT-kysymys

Pakettirivillä nykyinen versio on oranssi ja saatavilla oleva versio vihreä, kuten RPI-updaterissa. Vihreä väri ei ole turvallisuusarvio; automaattisen päivityksen säännöt ja rivin ✓/!-merkinnät säilyvät ennallaan.

Suuret ja epäselvät lukitsemattomat formula-päivitykset näytetään listan alussa ryhmässä `Automaattisen ajon estävät päivitykset`. Niiden nimi on oranssi ja rivillä on ⏸-merkki sekä teksti `estää automaattisen ajon`. Ne ovat samat paketit, joiden vuoksi nykyinen riippuvuussuojaus estää pienten päivitysten automaattisen ajon. Sovellus ei selvitä yksittäisiä riippuvuussuhteita; ryhmä ei tarkoita, että jokainen muu paketti riippuisi näistä paketeista.

Pakettirivin alavalikossa `Kysy ChatGPT:ltä` avaa uuden keskustelun valmiiksi täytetyllä kysymyksellä (`codex://new?prompt=…`), samalla tavalla kuin RPI-updaterissa. Linkin avaaminen edellyttää sitä tukevaa asennettua sovellusta. Kysymys sisältää paketin nimen, formula/cask-tyypin, asennetut ja saatavilla olevan version sekä lukitustilan. Se pyytää suomenkielistä selvitystä muutoksista, tietoturvakorjauksista ja käytännön vaikutuksista virallisine verkkolähteineen. Toiminto ei tarvitse API-avainta. `Muokkaa tai kopioi kehote…` avaa muokattavan tekstin, jonka voi kopioida tai avata keskusteluun. Jos linkkiä ei voida avata, sama muokkausikkuna tarjotaan automaattisesti. Muokkaukset koskevat tätä kysymystä; niitä ei tallenneta pysyväksi malliksi. Kehotteen avaaminen ei käynnistä päivitystä.

## Ohitukset

Paketin alavalikosta voi valita `Ohita tämä versio` tai `Ohita paketti`. Versio-ohitus koskee täsmälleen nyt tarjottua versiota; seuraava eri versio tulee jälleen seurantaan. Pakettiohitus koskee kaikkia versioita. Formula ja cask samalla nimellä käsitellään erikseen.

Ohitetut päivitykset piilotetaan oletuksena ja jätetään pois sekä automaattisista että käsin sovelluksesta käynnistetyistä päivityksistä. `Näytä ohitetut` näyttää ne, ja paketin `Palauta ohitus` palauttaa seurannan. `Palauta ohituksia` -valikosta voi palauttaa myös sellaisen ohituksen, jolle ei juuri nyt ole saatavilla päivitystä. Ohitukset säilyvät uudelleenkäynnistyksissä tiedostossa `~/Library/Application Support/BrewUpdater/ignored.json`.

Homebrew saattaa päivittää nimeämättömiä riippuvuuksia. Siksi ohitettu, lukitsematon ja vanhentunut formula estää kaikki sovelluksen päivitysajot, kunnes ohitus palautetaan. Jos ajossa päivitetään cask-sovelluksia, myös ohitettu vanhentunut cask estää ajon. Tämä on varovainen koko ajon suojaus, ei todettuun riippuvuussuhteeseen perustuva rajaus. Homebrewn pin-lukituksia ei muuteta. Ohituksia ei voi muuttaa käynnissä olevan päivitysajon aikana. Sovelluksen ulkopuolella ajettu Homebrew ei noudata näitä ohituksia.

## Yksittäisen paketin päivittäminen

Paketin alavalikon `Päivitä tämä paketti…` näyttää paketin tunnisteen, asennetut versiot ja tavoiteversion sekä kysyy vahvistuksen (oletus Peruuta). Komento ajetaan Terminalissa vain nimetylle formula- tai cask-paketille, ja tulos kirjataan historiaan. Myös suuren päivityksen voi hyväksyä tätä kautta. Homebrew voi samalla asentaa tai päivittää riippuvuuksia sekä riippuvaisia paketteja.

Lukittua tai ohitettua pakettia ei päivitetä. Palauta ohitus ensin. Sama riippuvuuksien suojaus kuin muissakin päivitysajoissa voi estää ajon, jos muita paketteja on ohitettu. Terminalissa tarkistetaan uudelleen paketin tunniste, asennetut versiot, tavoiteversio ja ohitustila. Jos ne ovat muuttuneet, päivitys estetään ja se täytyy vahvistaa uudelleen tuoreelta listalta. Toiminto käyttää samaa ajolukkoa ja historiaa kuin muut pakettitoiminnot.

## Paketin poistaminen

Päivityslistan paketin alavalikossa on `Poista paketti…`. Vahvistuksessa näytetään nimi, formula/cask-tyyppi, asennetut versiot ja tarkka tunniste. Oletus on Peruuta. Lukittuja paketteja ei poisteta sovelluksen kautta. Ohitetun paketin poistotoiminto löytyy valitsemalla ensin `Näytä ohitetut`. Toiminto koskee tässä listassa näkyviä paketteja, ei kaikkien asennettujen pakettien luetteloa.

Poisto ajetaan Terminalissa komennolla `brew uninstall --formula/--cask nimi`. Ennen komentoa tarkistetaan, että asennetut versiot vastaavat käyttäjän vahvistamia tietoja. Jos tiedot ovat muuttuneet, poisto estetään ja se täytyy vahvistaa uudelleen tuoreelta listalta. Riippuvuussuojausta ei ohiteta eikä `--force`-, `--zap`- tai `--ignore-dependencies`-valitsimia käytetä. Homebrewn automaattinen riippuvuuksien siivous estetään ympäristömuuttujalla `HOMEBREW_NO_AUTOREMOVE=1`. Homebrewn normaali poistokäyttäytyminen määrää, mitä paketin oma poisto tekee.

Poistot ja päivitykset käyttävät samaa ajolukkoa. Valmistunut poistokomento ja sen tulos tallennetaan historiaan toimintona `Poisto`, ja lista tarkistetaan uudelleen ilman välitöntä automaattista päivitysajoa. Vanhemmat historiarivit säilyvät luettavina päivityksinä. Sovellus ei käynnistä poistoja automaattisesti.

## Valikkorivin kuvake ja tila

Pakettikuvake ja päivitysten lukumäärä käyttävät macOS:n tavallista, valikkorivin taustaan mukautuvaa väriä kuten muutkin valikkorivikuvakkeet. Pakettirivien versioiden värit säilyvät valikon sisällä.

Tarkistuksen ja pakettitoiminnon eteneminen, odottavien päivitysten lukumäärä sekä virheet näkyvät valikon teksteissä ja kuvakkeen vihjeessä. Ohitettuja päivityksiä voi olla, vaikka seurattavien päivitysten lukumäärä olisi nolla. Päivitysvirhe poistuu seuraavan onnistuneen pakettitoiminnon jälkeen.

Päivitysajon lukkoa tarkkaillaan kahden sekunnin välein. Valmistuneen ajon jälkeen lista tarkistetaan uudelleen ilman välitöntä uutta automaattista päivitysyritystä.

## Tapahtumahistoria

`Historia…` avaa hakuikkunan, jossa näkyvät paketti, aikaleima, ennen ajon alkua havaittu versio, tavoiteversio, automaattinen tai käsin käynnistetty ajo sekä tulos ja mahdollinen virhe. Historia säilyy tiedostossa `~/Library/Application Support/BrewUpdater/history.jsonl`. Vioittuneet rivit ohitetaan ja niiden määrä näytetään; lukemisen ja kirjoittamisen virheet ilmoitetaan.

Historiaan kirjataan vain sovelluksen käynnistämät valmistuneet pakettikohtaiset päivityskomennot. Onnistuminen perustuu Homebrewn paluukoodiin. Tavoite ei ole jälkikäteen varmistettu asennettu versio, ja aiempi komento on voinut jo päivittää saman paketin riippuvuutena. Muiden työkalujen muutoksia ja Homebrewn sivuvaikutuksena päivittämiä riippuvuuksia ei kirjata erillisinä tapahtumina. Tarkistukset, ennen päivityskomennon käynnistystä perutut tai estetyt ajot sekä väkisin lopetetut prosessit eivät tuota historiariviä.

## Poistaminen

```sh
launchctl bootout "gui/$(id -u)/fi.local.BrewUpdater"
rm -rf "$HOME/Applications/BrewUpdater.app"
rm -f "$HOME/Library/LaunchAgents/fi.local.BrewUpdater.plist"
```

Asetukset jäävät käyttäjän oletusasetuksiin (`fi.local.BrewUpdater`). Ohitukset, historia, ajon tulos, ajolukot ja virkistysmerkki jäävät kansioon `~/Library/Application Support/BrewUpdater`.

Homebrewn komentojen viite: https://docs.brew.sh/Manpage

## Päätesyöte ja allekirjoitus

Interaktiiviset Homebrew-komennot käynnistetään samassa etualan prosessiryhmässä kuin Terminalissa ajettava sovellus, jotta myös salasana- ja vahvistuskysymykset voivat lukea syötettä. Rakentaminen ei päivitä jo asennettua sovellusta: aja `zsh scripts/install.sh`, jotta korjaukset tulevat käyttöön.

Build allekirjoitetaan oletuksena paikallisesti ad hoc -allekirjoituksella, joka ei sisällä konekohtaista varmenteen tunnistetta. Avainnipussa olevan allekirjoitusidentiteetin voi antaa buildille näin:

```sh
security find-identity -v -p codesigning
CODE_SIGN_IDENTITY="Apple Development: Nimi (TEAMID)" zsh scripts/build.sh
```

`CODE_SIGN_IDENTITY`-arvoksi käy myös identiteetin SHA-1-tunniste. Allekirjoituksen vaihtuminen voi vaatia Terminalin ohjausluvan uudelleen.
