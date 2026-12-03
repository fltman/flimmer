# Hemligheter i Flimmer

Hela listan över vad servern och appen håller hemligt (var det ligger, i vilken form, vem som
kan läsa det, om det lämnar Macen eller servern, och hur det byts) står på ETT ställe: serverns
`docs/SECRETS.md` (repot `videoproducer`, publikt som github.com/fltman/flimmer-server). Den här
filen pekar dit och säger vad appen själv har.

Appens egna poster, alla i nyckelringen under byggets egen tjänst (`com.brattoo.flimmer` i det
släppta bygget, `com.brattoo.flimmer.debug` i ett Debug-bygge, och varje annan kopia under sitt
eget bundle-id, som en gästkopia eller releaserepetitionens `com.brattoo.flimmer.rehearsal`: ingen
annan kopia läser det släppta byggets poster, `AppIdentity.keychainService`) och bara genom `Keychain` i SparkKit
(`Support/Keychain.swift`, den enda koden som rör nyckelringen; med `-ai.noKeychain YES` i ett
Debug-bygge rör den ingenting och håller allt i minnet):

| Post (konto) | Vad | Kod |
|---|---|---|
| `local-ai-key.<leverantör>` | användarens egna leverantörsnycklar i fristående läge | `Local/LocalAIKeys.swift` |
| `custom-model.<modellens id>` | en egen modells nyckel i fristående läge; ligger aldrig i den lokala databasen | `Local/LocalCustomModelKeys.swift` |
| `settings-encryption-key` | hjälpprocessens krypteringsnyckel (`SETTINGS_ENCRYPTION_KEY`), skapad första gången fristående läge startar | `Local/LocalCustomModelKeys.swift` (`LocalEncryptionKey`) |
| `tokens@<värd>` | inloggningens token mot en server | `Networking/APIClient.swift` (`KeychainTokenStore`) |

Regler som koden och testerna håller:

- En nyckel lämnas till hjälpprocessen i dess miljö vid start och, för varje ändring därefter, i
  en förfrågans kropp över hjälpprocessens egen kanal (`PUT /local/keys`, bakom engångshemligheten):
  `LocalServer.handKeys`. Hjälpprocessen startas aldrig om för en nyckel. Nyckeln står aldrig i
  en fil, i en logg, i databasen eller i ett kommandoradsargument (`LocalModeTests`).
- En egen modells nyckel som en äldre version lämnade i den lokala databasen flyttas till
  nyckelringen vid start, och först när den ligger där töms den ur databasen
  (`LocalServer.syncKeys`, `LocalCustomModelKeys.adopt`). I en körning med `-ai.noKeychain`
  flyttas ingenting.
- Mot en server ser bara arbetsytans ägare och administratörer hur nycklarna förvaras
  (`KeyStorageNotice`): varningen när de ligger okrypterade, och felet på raden för en nyckel
  servern inte kan läsa.
- Agent-API:t kan varken läsa eller sätta en nyckel, och drar tillbaka EN delningslänk i taget
  (`SecretsTests.theAgentAPICannotRevokeEveryLinkOrTouchAKey`).
- `SecretsTests.everyKeychainItemOfTheAppIsInTheInventory` fäller en ny nyckelringspost som
  inte står i serverns inventering.

Leverantörsreglerna för serien gäller också här: en nyckel per app, i nyckelringen, aldrig i en
logg, databas eller säkerhetskopia.
