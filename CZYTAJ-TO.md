# DPF Insignia

Aplikacja na iPhone'a (iOS 16 lub nowszy). Sama łączy się z adapterem Vgate iCar Pro przez Bluetooth
i pokazuje stan filtra DPF w Oplu Insignia: ilość sadzy, trwające wypalanie i jego postęp,
kilometry od ostatniego wypalania, szacunek do następnego oraz temperaturę spalin.
Tylko odczytuje dane, niczego w aucie nie zmienia.

## Instalacja bez Maca (Windows)

1. Załóż darmowe konto na github.com i utwórz nowe repozytorium (Public, wtedy budowanie jest darmowe).
2. Kliknij „uploading an existing file” i przeciągnij **całą zawartość** tego folderu, razem z folderem `.github`. Zatwierdź przyciskiem „Commit changes”.
3. Wejdź w zakładkę **Actions**. Po kilku minutach otwórz zakończone zadanie i na dole, w sekcji Artifacts, pobierz `DPFInsignia`. W środku jest plik `DPFInsignia.ipa`.
4. Zainstaluj na komputerze program Sideloadly (sideloadly.io). Podłącz iPhone'a kablem, przeciągnij plik `.ipa`, wpisz Apple ID i kliknij Start. Bezpieczniej użyć osobnego Apple ID, założonego tylko do tego.
5. Na iPhonie: Ustawienia → Ogólne → VPN i zarządzanie urządzeniem → zaufaj swojemu Apple ID. Potem Ustawienia → Prywatność i ochrona → Tryb dewelopera → włącz.

Nie widzisz nic w Actions? Folder `.github` się nie wgrał. Wybierz Add file → Create new file,
wpisz nazwę `.github/workflows/zbuduj.yml` i wklej zawartość tego pliku.

## Instalacja z Makiem

1. Otwórz `DPFInsignia.xcodeproj` w Xcode 16 lub nowszym.
2. Kliknij projekt po lewej, potem Signing & Capabilities i wybierz swój Team (wystarczy darmowe Apple ID).
   Jeśli Xcode zgłosi zajęty identyfikator, zmień Bundle Identifier na własny.
3. Podłącz iPhone'a, wybierz go na górnym pasku i kliknij przycisk ▶.

**Ważność:** z darmowym Apple ID aplikacja działa 7 dni i trzeba ją zainstalować ponownie
(Sideloadly potrafi robić to automatycznie). Płatne konto Apple Developer wydłuża to do roku.

## Pierwsze uruchomienie

1. Wepnij Vgate w gniazdo OBD i włącz zapłon.
2. **Nie paruj** adaptera w Ustawieniach iPhone'a. Zamknij inne aplikacje OBD, bo adapter obsługuje jedną naraz.
3. Otwórz aplikację i zezwól na Bluetooth. Resztę zrobi sama, a adapter zapamięta.
4. W aplikacji: Ustawienia → Ustaw otwieranie po wejściu do auta. Tam są kroki dla aplikacji Skróty.

## Gdy coś nie działa

- **Nie znajduje adaptera:** zapłon włączony, adapter wyjęty i wpięty ponownie, inne aplikacje OBD zamknięte.
- **Dziwne wartości:** Ustawienia → Kody silnika → wybierz drugi zestaw.
- **Brak danych o sadzy:** Ustawienia → Skan diagnostyczny → Wyślij wynik. Z tego raportu można dodać właściwe kody.

## Skąd są kody DPF

Opel ich nie publikuje. Sprawdzili je kierowcy w swoich autach:

- starsze 2.0 CDTI (A20DT…): kody 223274, 223275, 223277
  <https://www.motor-talk.de/forum/android-torque-pro-obd2-dpf-reinigung-auslesen-t3874003.html>,
  <http://jakubdziworski.github.io/obd/bluetooth/arduino/car/2020/07/13/arduino-obd-dpf-monitor-insignia.html>
- dodatkowe wartości dla starszych silników (średnie, liczba przerwanych)
  <https://torque-bhp.com/community/main-forum/vauxhall-opel-gm-dpf-pid/paged/14/>
- 1.6 CDTI i nowsze 2.0 CDTI (B16, B20, D20): kody 22336A, 223039, 2220FA
  <https://www.opelastraclub.com/t27293-pids-para-torque>,
  <https://insignia-club.pl/viewtopic.php?t=6555>

W nowszych silnikach sygnał wypalania (2220FA) nie u każdego działał, dlatego aplikacja sprawdza też
temperaturę spalin i wtedy pisze „prawdopodobnie”.
