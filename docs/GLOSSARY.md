# Ordlista: Flimmers engelska

> **Låst.** Facktermerna nedan ("Facktermer på svenska") och orden i tabellerna är beslutade av ägaren
> 2026-11-17 och ändras inte utan honom. `GlossaryTermsTests` (SparkKit) fäller en svensk katalogtext med
> "tagning", "ögonblicksbild", "bildmanus" eller "arbetsyta" om canvasen (arbetsyta är bara kontot; nycklarna
> där ordet betyder kontot står i testets lista). Ett ord i bildlig mening står kvar och är undantaget i testet
> (`figurative`): Save the Cats öppningsbild, "En ögonblicksbild av huvudpersonens problem", är ingen snapshot.

De engelska ord som appens texter använder för Flimmers begrepp. Alla som skriver engelska i
strängkatalogerna (`App/Resources/Localizable.xcstrings`, SparkKits `Resources/Localizable.xcstrings`)
följer listan, så att samma sak heter samma sak i hela appen. Reglerna för hur en text slås upp
står i `docs/DEVELOPMENT.md`, "Språk".

Källor, i den här ordningen: Apples engelska för menyer och standardkommandon; manualen
(`site/manual`, som redan glosar de svenska termerna) där den är konsekvent; annars det ord
filmbranschen använder.

## Skrivregler

- **Versaler.** Regeln är seriens gemensamma och gäller alla tre apparna; för Flimmer står den bara här. Menyval, knappar, fönster- och flikrubriker skrivs med Title Case som i Apples
  egna appar ("Put in the Trash", "Workspace Settings…", "Export Anyway"). Meningar, hjälptexter,
  felmeddelanden och VoiceOver-texter skrivs som vanliga meningar ("The file is no longer on the
  server."). I löpande text är orden gemena: "the trash", "the canvas", "the timeline".
- **Tre punkter** (…) står kvar på val som öppnar en dialog, som på svenska.
- **Citattecken** är ”…” på svenska och “…” på engelska; apostrofen är ’.
- **Tal, belopp, datum och listor** skrivs aldrig in i texten för hand: de formateras med
  användarens region (`Localization.locale`, `Localization.number`, `Localization.list`).
- **Du-tilltal** blir "you". Appen säger inte "please" och inte "sorry".
- **Engelsk stavning** är amerikansk i appen ("color", "canceled", "license"), som macOS.
  Manualen har brittisk stavning på några ställen ("licences"); det rättas i manualens omgång.
- **Tjänster och produkter** heter som de heter: Flimmer, Glimmer, Jämmer, Copilot, fal.ai,
  OpenRouter, ElevenLabs, Final Cut Pro, ComfyUI.
- **Agent-API:ts ord översätts aldrig**: operationsnamn (`shots.update`), fältnamn och
  kommandonas API-titlar är engelska och fasta, vilket språk appen än körs på.

## Facktermer på svenska (beslutat 2026-11-17)

Gäller den SVENSKA texten. Det engelska ordet står oförändrat och får inga svenska verbändelser ("gör en take",
aldrig "takea"); bestämd form går bra ("taken", "den nya taken", "take 3"; plural "takes").

| Svenska appen säger | inte | Engelska |
|---|---|---|
| take, taken, takes | tagning | take |
| canvas, canvasen (ytan med noder) | arbetsyta, arbetsytan (arbetsyta är kontot) | canvas |
| snapshot | ögonblicksbild | snapshot |
| Storyboard (läget), storyboard i löptext | bildmanus | storyboard |
| shot, Shot list, story, moodboard, animatic, breakdown, voice-over, call sheet, look-dev, prompt | | samma |
| Tidslinje, inspelningsplan | | timeline, shooting schedule |
| Läsare, Redigerare (rollerna) | Läs, redaktör | Viewer, Editor |
| Copilot (alltid med versal) | copilot | Copilot |


## Begrepp

| Svenska | Engelska | Anmärkning |
|---|---|---|
| shot, shoten | shot | Samma ord på båda språken. |
| take (inte "tagning") | take | Beslutat 2026-11-17: svenskan säger take, taken, takes. |
| klipp (på tidslinjen, i ett shot) | clip | "Klipp" som kommando (⌘X) är "Cut". |
| ljudklipp | audio clip | |
| scen | scene | |
| story, berättelse | story | Svenskan har båda orden; engelskan har ett. |
| avsnitt | episode | |
| projekt | project | |
| arbetsyta (kontot som delar projekt, nycklar och medlemmar) | workspace | |
| canvas, canvasen (ytan med noder; inte "arbetsytan") | canvas | Beslutat 2026-11-17: arbetsyta är bara kontot. På engelska alltid "canvas", aldrig "workspace". |
| nod | node | |
| lapp | sticky note | Kommandot: "New Sticky Note". Manualen säger "Note" om rubriken "Lapp: …". |
| ram | frame | |
| portal | portal | |
| grupp | group | "Dela upp grupp" är "Ungroup". |
| ljusbord | lightbox | Manualens ord (13 träffar). |
| bibliotek | library | |
| tillgång, asset | asset | |
| karaktär, rollfigur | character | |
| plats (i biblioteket, i ett manus) | location | |
| rekvisita | prop, props | |
| variant, tillstånd (av en karaktär eller plats) | variant, state | "Variant i biblioteket" är "variant"; "tillstånd" i bibliotekets detaljvy är "state". |
| referens, referensbild | reference, reference image | |
| stilreferens | style reference | Moodboard-slaget, projektets look. Promptradens knapp: "Stilreferens: …" / "Style Reference: …". |
| moodboard | moodboard | |
| palett | palette | |
| storyboard (inte "bildmanus") | storyboard | Läget heter Storyboard. |
| shot list | shot list | Läget heter "Shot List". |
| tidslinje | timeline | |
| spår, ljudspår | track, audio track | |
| spelhuvud | playhead | |
| manus | screenplay | Läget och dokumentet. "Från manus till animatic" är "From Script to Animatic" (manualens ord). Manusmodell: "screenplay model". |
| manusverktyg | screenplay tools | Manualen säger "Script tools" på ett ställe. |
| AI-skribenten | the AI writer | |
| AI-dramaturgen | the AI dramaturg | |
| replik | line | "Dialog" som blocktyp i manuset är "Dialogue". |
| produktion | production | |
| inspelningsdag, dag | shooting day, day | |
| inspelningsordning | shooting order | |
| schema | schedule | |
| dagbesked | call sheet | |
| platsrekognosering, platsrapport | location scouting, scout report | |
| tidrapport | time report | |
| rättighetskedja | chain of title | |
| ändringsspridning | change propagation | |
| animatic | animatic | |
| hörspel, radioteater | radio play | |
| voice-over | voice-over | |
| läppsynk | lip sync | Som rubrik "Lip Sync"; verbet "to lip sync". |
| röst | voice | |
| ljud | sound | Filer och material är "sound" ("sound file", "add as sound"). Spår och klipp på tidslinjen är "audio" ("audio track", "audio clip"), som i klipprogram. |
| bild | image | En bildfil eller en bild på canvasen. "Bilden" i en film (bild och ljud) är "picture": "sound but no picture". |
| film, video | film, video | "Film" för en filmfil som spelas ("the film cannot be played"); "video" för materialslaget och genereringen ("Image / Video", "video take", "Generate the video"). |
| bildruta | frame | |
| miniatyr | thumbnail | |
| original | original | |
| bildfrekvens | frame rate | |
| upplösning | resolution | |
| bildförhållande | aspect ratio | |
| generera, generering | generate, generation | |
| prompt | prompt | |
| modell | model | |
| leverantör | provider | |
| nyckel, API-nyckel, AI-nyckel | key, API key, AI key | "AI-nycklar" är användarens egna nycklar i lokalt läge; "API-nycklar" är arbetsytans. |
| skala upp | upscale | |
| snabbåtgärd | quick action | |
| 3D-värld, 3D-visare | 3D world, 3D viewer | |
| kostnad, pris | cost, price | "kostnad okänd" är "cost unknown"; "Uppskattat pris" är "Estimated price". |
| gratis | free | |
| betald (operation) | paid | |
| papperskorg | trash | "Lägg i papperskorgen" är "Put in the Trash" (knapp) och "put in the trash" (löpande text), manualens ord. "Radera för gott" är "Delete for Good". |
| återställ | restore | "Återställ" efter en ändring i ett fält (ångra till sparat) är "Revert". |
| radera | delete | När saken försvinner (Apples ord: Radera/Delete). |
| ta bort | remove | När något bara lämnar en lista eller en plats men finns kvar: en medlem ur ett projekt, en länk ur listan, en referens ur en prompt ("remove a member"). |
| göm | hide | I menyer och på knappar, som i Apples egna menyer (inte "dölj"). |
| återkalla (en länk) | revoke | |
| delningslänk | share link | |
| kundlänk | client link | "Dela med kund…" är "Share with Client…". |
| kund | client | |
| medlem | member | "Ta bort från projektet" är "Remove from the Project" (personen finns kvar). |
| Egna modeller | Custom Models | |
| Serverns standard | Server Default | |
| Analys (för arbetsytan) | Analytics | Bildanalys är "Image Analysis". |
| notis | notification | |
| Tilldelat / Förbrukat / Kvar (krediter) | Allocated / Used / Left | |
| Tills vidare (en länk utan slutdatum) | Until Further Notice | |
| profilbild | profile picture | Den enda "picture" utanför film: bilden av en person. |
| ägare | owner | |
| redigerare (projektroll) | editor | |
| Läsare (märket på ett projekt man bara får läsa; rollen heter Läsare överallt) | Viewer | |
| administratör | admin | |
| redigerare (arbetsytans roll, samma ord som projektets; inte "redaktör") | editor | |
| läsare | viewer | "Du har bara läsrätt" är "You have read-only access". |
| bjud in | invite | |
| kommentar | comment | "Lös" är "Resolve". |
| teamchatt | team chat | |
| historik, version, snapshot (inte "ögonblicksbild") | history, version, snapshot | "Version" bara med vad det är en version av (beslutat 2026-12-01). En take och en gren kallas aldrig version. |
| Bildversioner…, bildversion | Image Versions…, image version | En bilds sparade versioner (högerklick › Verktyg). |
| Objekthistorik | Item History | Ett objekts händelser på canvasen. |
| Snapshots och sparade canvasar…, sparad canvas | Snapshots and Saved Canvases…, saved canvas | Verktyg-menyn (⌘Y); flikarna Projektsnapshots och Sparade canvasar. |
| Versioner (manusets), Manusversioner där sammanhanget inte är manuset | Versions, Screenplay Versions | Revisioner står kvar (branschord). |
| stilförval, Egna stilförval | style preset, Custom Style Presets | Promptradens stilord (Cinematic …); inte stilreferensen. |
| mall | template | "Från mall…" är "From Template…". |
| Start (startsidan i sidofältet) | Home | |
| sidopanel | side panel | "Show Side Panel", "Hide Side Panel". |
| Sök och kommandon | Search and Commands | |
| Senaste (projekt) | Recent | |
| saknade filer, Filer som saknas… | missing files, Missing Files… | |
| (kopia) | (copy) | Namnet på ett duplicerat shot. |
| förinställning | preset | |
| säkerhetskopia | backup | |
| arbetssätt | way of working | Inställningsfliken: "Way of Working". |
| Arbeta på den här Macen | Work on This Mac | Lokalt läge. I löpande text: "works on this Mac". |
| Anslut till en server | Connect to a Server | |
| den som driver/kör servern | whoever runs the server | |
| hjälpprocessen | the helper | Syns sällan för användaren. |
| syskonapp | sibling app | |
| logga in, logga ut | sign in, sign out | Knappen: "Sign In". Rubriken: "Sign In to Flimmer". |
| skapa konto | create account | Knappen: "Create Account". |
| serveradress | server address | |
| börja om (med ett tomt bibliotek) | start over | "Start Over with an Empty Library…" |
| Försök igen | Try Again | |
| Visa mappen | Show Folder | |
| Köra en egen server (manualens kapitel) | Running Your Own Server | Kapitlets rubrik i manualen, som länktext. |
| e-post | email | |
| lösenord | password | |
| Inställningar | Settings | "Inställningar för arbetsytan" är "Workspace Settings". |
| inget har skickats och inget har kostat något | nothing has been sent and nothing has cost anything | Står ordagrant så efter varje vägran före ett betalt anrop. |

## Status och små ord

| Svenska | Engelska |
|---|---|
| Utkast | Draft |
| Pågår | In Progress |
| Klar, Klart | Done |
| Godkänd | Approved |
| Misslyckades | Failed |
| Avbryt | Cancel |
| Stäng | Close |
| Spara | Save |
| Lägg till | Add |
| Byt namn… | Rename… |
| Kör | Run |
| Skicka | Send |
| Exportera ändå | Export Anyway |
| på / av (ett reglage, för VoiceOver) | on / off |
| N till ("och 3 till") | N more ("and 3 more") |

## Menyer (Apples engelska)

| Svenska | Engelska |
|---|---|
| Arkiv | File |
| Redigera | Edit |
| Innehåll | View |
| Ordna | Arrange |
| Verktyg | Tools |
| Fönster | Window |
| Hjälp | Help |
| Ångra / Gör om | Undo / Redo |
| Klipp ut / Kopiera / Klistra in | Cut / Copy / Paste |
| Markera allt | Select All |
| Radera | Delete |
| Duplicera | Duplicate |
| Sök… | Find… |
| Inställningar… | Settings… |
| Avsluta Flimmer | Quit Flimmer |
| Om Flimmer | About Flimmer |
| Göm Flimmer / Göm övriga / Visa alla | Hide Flimmer / Hide Others / Show All |
| Stäng fönster | Close Window |
| Minimera / Zooma | Minimize / Zoom |
| Sök efter uppdateringar… | Check for Updates… |
| Alla kommandon… | All Commands… |
| Avsluta ändå | Quit Anyway |
| Till din agent | For Your Agent |
| Kortkommandon | Keyboard Shortcuts |
| Licenser | Licenses |
| Kommandopalett… | Command Palette… |
| Zooma för att visa allt | Zoom to Fit |
| Verklig storlek | Actual Size |
| Visa i Finder | Show in Finder |

Kommandonas engelska API-titlar (`WorkflowCommand.apiTitle`, det `commands.list` svarar med)
följer samma ord. De är fasta: en ändring där är en ändring av agent-API:t.

## Där manualen säger emot sig själv

Manualen glosar samma svenska term på två sätt på de här ställena. Ordlistan väljer det
första; manualen rättas när dess termer byts till appens engelska (steg 6 i planen).

| Svenska | Manualen säger | Ordlistan |
|---|---|---|
| Manus | Screenplay (3), Script (1); "Manusverktyg" är "Script tools", "Manus som hör till storyn" är "Scripts" | screenplay (utom i "From Script to Animatic") |
| Ta bort | Delete (3), Remove (3) | delete; remove bara när saken finns kvar |
| Ljud | Audio, Sound, sound | sound för filer, audio för spår och klipp |
| Bild | Image (rubriker), picture (i texterna om filer: "as film, sound or picture", "The picture is animated") | image; picture bara för bilden i en film |
| Använd som projektbild | Use as project picture, Use as project image | Use as Project Image |
| Antal | Number, Count | Count för en räknad mängd, Number för ett nummer |
| Bithastighet | Bit rate, Bitrate | Bit Rate |
| Senaste | Recent, Latest | Recent för en lista över det senast använda, Latest för den nyaste |
| Återställ | Restore (5), Revert (1) | restore; revert för ett fält |
| Lapp | Note ("Lapp: …"), sticky note ("Ny lapp") | sticky note |
| Papperskorgen | Trash, "the workspace's trash of projects" | trash |
| Lägg i / Flytta till papperskorgen | Put in the trash, Move to the trash | Put in the Trash för "Lägg i", Move to the Trash för "Flytta till" |
| delningslänk, kundlänk | share link (2), client link (3), review link (1) | share link för länken, client link där svenskan säger kundlänk |
| papperskorg | trash (78), bin (2) | trash |
