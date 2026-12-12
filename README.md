# BatteryWidget

![macOS](https://img.shields.io/badge/macOS-14%2B-blue)
![Swift](https://img.shields.io/badge/Swift-6-orange)
![License](https://img.shields.io/badge/license-MIT-green)

**Painel flutuante para macOS que mostra a bateria e a localização atual — ou a última
conhecida — de todos os dispositivos da sua Apple Account.**

O BatteryWidget faz login no iCloud dentro do próprio app, consulta o serviço **Buscar
(Find My)** e mostra tudo em um painel que fica sobre as outras janelas. Não é um widget do
WidgetKit: é uma janela `NSPanel` real, o que permite mapa interativo e não exige conta paga
de desenvolvedor.

> ⚠️ O Buscar **não é uma API pública da Apple**. É o mesmo serviço privado usado pelo
> iCloud.com, que pode mudar ou parar de funcionar sem aviso. Use por sua conta e risco.
> O app não envia nada para servidores de terceiros.

---

## Índice

- [Recursos](#recursos)
- [Requisitos](#requisitos)
- [Compilar](#compilar)
- [Instalar](#instalar)
- [Primeiro uso](#primeiro-uso)
- [Como usar](#como-usar)
- [Como funciona](#como-funciona)
- [Privacidade e segurança](#privacidade-e-segurança)
- [Limitações e riscos](#limitações-e-riscos)
- [Solução de problemas](#solução-de-problemas)
- [Desenvolvimento](#desenvolvimento)
- [Distribuição gratuita](#distribuição-gratuita)
- [English](#english)
- [Licença](#licença)

---

## Recursos

- **Painel flutuante** sempre visível (opcional), arrastável, redimensionável, com cantos
  arredondados e material translúcido. Aparece em todos os Spaces e sobre apps em tela cheia.
- **Lista de dispositivos** da conta, agrupada por tipo, com bateria em %, estado de carga e
  resumo da localização.
- **Mapa interativo** com todos os dispositivos que reportam localização; clique em um
  dispositivo para selecionar e centralizar.
- **Localização atual ou última conhecida**, com horário, precisão em metros e selo de dado
  desatualizado.
- **Menu bar** com a bateria do dispositivo selecionado no painel (ou do dispositivo de menor
  bateria antes de haver seleção), com cores verde/laranja/vermelho.
- **Ajustes**: conta, intervalo de atualização, tamanho, opacidade, sempre no topo, iniciar no
  login e idioma do sistema.
- **pt-BR e en**.
- **Cache local** do último resultado para abrir o painel mesmo offline.
- **Sem telemetria, sem analytics, sem servidor próprio.**
- **Sem conta paga**: build local com Command Line Tools e assinatura ad-hoc.

---

## Requisitos

| Item | Detalhe |
|---|---|
| macOS | 14 (Sonoma) ou superior |
| Ferramentas | Xcode Command Line Tools (`xcode-select --install`) |
| Swift | 6.x (o que vem com as Command Line Tools) |
| Conta | Apple Account com o Buscar ativo |
| Espaço | ~20 MB |
| Conta de desenvolvedor | **Nenhuma** |

Verifique o ambiente:

```bash
sw_vers
swift --version
xcode-select -p
```

Se `xcode-select -p` falhar, instale as ferramentas:

```bash
xcode-select --install
```

---

## Compilar

```bash
git clone https://github.com/EspetoRx/battery-widget.git
cd battery-widget
make app
```

O resultado é:

```
build/BatteryWidget.app
```

O comando `make app` executa `scripts/build-app.sh`, que:

1. compila em release com SwiftPM (`swift build -c release`);
2. monta o bundle `.app` (`Contents/MacOS` e `Contents/Resources`);
3. copia `Info.plist`, ícone e as traduções `en` / `pt-BR`;
4. assina **ad-hoc** (`codesign --force --deep --sign -`);
5. valida a assinatura com `codesign --verify --deep --strict`.

Não é necessário Xcode completo, `.xcodeproj`, notarização, Developer ID ou provisioning
profile.

### Atalhos do Makefile

| Comando | O que faz |
|---|---|
| `make app` | Compila em release, monta e assina o `.app` |
| `make run` | Compila e abre o app |
| `make install` | Compila e copia para `/Applications` |
| `make test` | Roda os testes unitários |
| `make icon` | Regenera `Resources/AppIcon.icns` |
| `make clean` | Remove `.build/` e `build/` |

### Compilar sem Make

```bash
./scripts/build-app.sh
open build/BatteryWidget.app
```

Build de debug apenas do executável:

```bash
swift build
swift build --show-bin-path
```

> O executável de debug não tem `Info.plist`, ícone nem traduções. Para testar o app de
> verdade, use `make app` ou `make run`.

### Compilar no Xcode

O projeto é SwiftPM puro, sem `.xcodeproj`:

```bash
open Package.swift
```

O Xcode consegue compilar e depurar o target `BatteryWidget`, mas o bundle gerado por ele
não é o mesmo do script (sem `LSUIElement`, ícone e `.lproj`). Use o Xcode para
desenvolvimento e `make app` para gerar o app final.

### Assinatura

O app é assinado **ad-hoc** (`codesign -s -`). Isso é suficiente para uso local e para o
Keychain, mas:

- a assinatura muda a cada build;
- um `.app` baixado da internet pode ser bloqueado pelo Gatekeeper;
- depois de um rebuild, o macOS pode negar acesso ao item antigo do Keychain — o app então
  pede login novamente.

---

## Instalar

### Opção 1: `make install` (recomendada)

```bash
make install
open /Applications/BatteryWidget.app
```

O `make install` compila e copia o bundle com `ditto` para:

```
/Applications/BatteryWidget.app
```

Em contas administradoras o `/Applications` já é gravável. Se não for, use
`make install INSTALL_DIR="$HOME/Applications"` (ou `sudo make install`) e ajuste os
caminhos abaixo.

### Opção 2: copiar um build já feito

```bash
mkdir -p /Applications
ditto build/BatteryWidget.app /Applications/BatteryWidget.app
open /Applications/BatteryWidget.app
```

### Opção 3: Homebrew (opcional, requer uma tag)

A fórmula em `Formula/battery-widget.rb` é um **modelo**. Ela baixa um tarball de uma tag e
confere o SHA-256; enquanto a tag `v1.0.0` não existir e o SHA não for preenchido, ela não
funciona.

Para publicar e instalar via fórmula:

```bash
git tag v1.0.0
git push origin v1.0.0

curl -L https://github.com/EspetoRx/battery-widget/archive/refs/tags/v1.0.0.tar.gz \
  -o /tmp/battery-widget-1.0.0.tar.gz
shasum -a 256 /tmp/battery-widget-1.0.0.tar.gz
```

Copie o SHA para `Formula/battery-widget.rb` e instale:

```bash
brew install --formula ./Formula/battery-widget.rb
battery-widget
```

Atualizações futuras:

```bash
brew upgrade battery-widget
```

> Se este repositório for renomeado para `homebrew-battery-widget` (ou a fórmula for movida
> para um tap), o comando passa a ser:
> `brew install EspetoRx/battery-widget/battery-widget`.

### Abrir depois

O app roda como agente (`LSUIElement`): **não aparece no Dock**. Ele fica na barra de menus.
Para abrir:

- Finder → Applications → BatteryWidget; ou
- Spotlight → “BatteryWidget”; ou
- `open /Applications/BatteryWidget.app`.

### Desinstalar

```bash
make uninstall

# opcional: remover sessão, cache e item de login
rm -f "$HOME/Library/LaunchAgents/dev.lucascarvalho.BatteryWidget.plist"
rm -rf "$HOME/Library/Application Support/BatteryWidget"
security delete-generic-password \
  -s dev.lucascarvalho.BatteryWidget.session -a icloud 2>/dev/null || true
```

---

## Primeiro uso

1. Abra o app. O painel aparece no canto superior direito e a janela **“Entrar no iCloud”**
   abre na frente.
2. **Use e-mail e senha.** O botão de **chave-senha (passkey) não funciona** dentro do
   `WKWebView`; escolha “Usar senha” / “Outras opções” se a Apple oferecer a passkey.
3. Digite o e-mail ou telefone da conta, clique em **Continuar**, informe a senha e conclua o
   **2FA** com o código enviado a outro dispositivo.
4. Se aparecer **“Confiar neste navegador”**, aceite.
5. Assim que o iCloud definir os cookies de sessão, a janela fecha, os cookies vão para o
   Keychain e o painel carrega seus dispositivos.
6. Clique em um dispositivo no painel; a barra de menus passa a mostrar a bateria dele (sem
   seleção, mostra o dispositivo de menor bateria).

> **Passkey:** a Apple bloqueia WebAuthn/passkey em navegadores embutidos. Isso é uma
> limitação do `WKWebView`, não do BatteryWidget. O login por senha + 2FA funciona.

A senha nunca é digitada no app: ela vai direto para o site da Apple dentro do webview. O app
guarda apenas os cookies de sessão, no Keychain.

---

## Como usar

### Painel

- **Arrastar:** pelo cabeçalho ou pelo fundo do painel.
- **Redimensionar:** pelas bordas (tamanho mínimo 320×420).
- **Fechar:** botão `×` no cabeçalho apenas **oculta** o painel; o app continua na barra.
- **Atualizar:** botão de seta no cabeçalho ou no rodapé.
- **Selecionar dispositivo:** clique na linha da lista ou no pino do mapa.
- **Abrir no Mapas:** botão de mapa no detalhe do dispositivo selecionado.
- O painel lembra posição, tamanho e opacidade entre execuções.

### Barra de menus

- **Clique esquerdo:** mostra/oculta o painel.
- **Clique direito:** menu com atualizar, entrar/sair, ajustes e sair.
- **Bateria:** a do dispositivo selecionado no painel; sem seleção, a do dispositivo de menor
  bateria. O tooltip mostra o nome e os detalhes.
- **Cores:** verde > 40%, laranja 20–40%, vermelho < 20%.
- Sem conta conectada, o item mostra um ícone de conta com interrogação.

### Ajustes

| Opção | Efeito |
|---|---|
| Conta | Mostra o e-mail mascarado e permite sair do iCloud |
| Tamanho | Pequeno (320×460), Médio (360×560), Grande (420×680) |
| Sempre no topo | Alterna o nível da janela entre flutuante e normal |
| Opacidade | 50% a 100% |
| Intervalo de atualização | 1 min a 1 hora (mínimo 60 s) |
| Iniciar no login | Cria um LaunchAgent em `~/Library/LaunchAgents` |
| Versão | Versão e build do bundle |

“Iniciar no login” passa a valer no **próximo login no macOS**. O agente aponta para o
executável atual e é atualizado automaticamente se o caminho mudar.

---

## Como funciona

```
┌──────────────────────────────┐
│ WKWebView (icloud.com)       │  login + 2FA na Apple
│  cookies X-APPLE-WEBAUTH-*   │
└──────────────┬───────────────┘
               │ Keychain (ThisDeviceOnly)
               ▼
       POST setup.icloud.com/setup/ws/1/validate
               │  → webservices.findme.url + dsInfo
               ▼
       POST {findme}/fmipservice/client/web/refreshClient
               │  → content[] com bateria e localização
               ▼
       DeviceMapper → AppleDevice
               │
       ┌───────┴────────┐
       ▼                ▼
  DeviceSnapshot    Painel / barra de menus
  (cache 0600)
```

- O login usa `WKWebsiteDataStore.default()` para manter o estado de navegador confiável da
  Apple; os cookies de sessão do iCloud são salvos no Keychain.
- A sessão é validada a cada 30 minutos ou quando o app abre. Se o Buscar responder
  `401/421/450` (ou se a sessão do Keychain não puder ser lida após um rebuild), o app tenta
  revalidar e renovar a sessão silenciosamente em segundo plano usando o `WKWebsiteDataStore`
  persistente, respeitando o limite máximo configurável de tentativas automáticas (padrão: 3)
  e o tempo máximo opcional de retenção da sessão antes de pedir um novo login manual.
- `refreshClient` é a mesma chamada usada pelo iCloud.com e pelo `pyicloud`; não há
  `initClient` no fluxo.
- Bateria `-1`/ausente vira “desconhecida”, nunca `0%`.
- Localização `0,0` é tratada como ausente.
- Um erro de rede não apaga o último snapshot bom.

### Onde ficam os dados

| Dado | Local |
|---|---|
| Cookies da sessão | Keychain, serviço `dev.lucascarvalho.BatteryWidget.session` |
| Último snapshot | `~/Library/Application Support/BatteryWidget/snapshot.json` (0600) |
| Preferências | `UserDefaults` do bundle |
| Iniciar no login | `~/Library/LaunchAgents/dev.lucascarvalho.BatteryWidget.plist` |
| Logs | `os.Logger`, com dados sensíveis marcados como privados |

---

## Privacidade e segurança

- A senha **nunca** passa pelo app; o formulário é o da Apple, dentro do `WKWebView`.
- Os cookies são bearer tokens: ficam no Keychain com
  `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, sem backup em nuvem.
- Nenhum cookie ou dado sensível é gravado em `UserDefaults`, arquivo plaintext ou log.
- Nenhum servidor próprio, analytics, crash reporting ou telemetria.
- “Sair do iCloud” apaga o item do Keychain, limpa o cache e limpa o WebKit.
- O app **não é sandboxed**. Isso é intencional para permitir assinatura ad-hoc e distribuição
  gratuita; o código é aberto para auditoria.
- O protocolo do Buscar é privado e não oficial; use com consciência do risco.

---

## Limitações e riscos

- **API não oficial:** a Apple pode mudar endpoints, campos ou exigir novas etapas de login.
  O app pode parar de funcionar até ser atualizado.
- **Risco de conta:** automação de serviços privados pode contrariar os termos da Apple. Use
  por sua conta e risco.
- **Sem WidgetKit, App Group, sandbox, app iOS ou App Store.** Widgets e apps iOS exigem time
  de desenvolvedor pago (ou expiram em 7 dias); o painel flutuante evita tudo isso.
- **Assinatura ad-hoc:** um `.app` baixado por HTTP/AirDrop pode ser bloqueado pelo Gatekeeper;
  instalado via build local/Homebrew, não. Após cada rebuild, pode ser necessário logar de novo.
- **Localização:** é a que a conta reporta. Dispositivos desligados, sem rede ou com o Buscar
  desativado mostram “Sem localização” ou a última posição conhecida.
- **Passkey:** não funciona no webview; use senha + 2FA.
- **Barra de menus cheia:** o macOS pode esconder ícones; use a personalização da barra ou
  feche outros apps.
- **Não é um app notarizado:** não há Developer ID. O código é aberto justamente para você
  poder compilar e conferir.

---

## Solução de problemas

| Sintoma | Causa provável | Solução |
|---|---|---|
| “O app não abre” / Gatekeeper | `.app` copiado de download | System Settings → Privacy & Security → “Open Anyway”, ou compile localmente |
| Passkey não funciona | WebAuthn bloqueado no `WKWebView` | Use e-mail + senha + 2FA |
| “Sem conta conectada” após o login | Cookies ainda não definidos ou `validate` falhou | Aguarde o iCloud terminar de carregar; a janela só fecha depois que a Apple confirma a sessão; se persistir, faça login de novo |
| A conta “desconecta” sozinha | `421/450` transitório, host do Buscar rotacionado, duas cópias do app abertas ou rebuild com assinatura ad-hoc diferente | O app já revalida e repete uma vez; feche cópias duplicadas; após rebuild pode ser preciso um novo login |
| “O Buscar não está disponível para esta conta.” | Buscar desativado ou conta sem configuração | Ative o Buscar em Ajustes no iPhone/Mac e conclua a configuração em icloud.com |
| “Não foi possível atualizar…” | Rede, sessão expirada ou API mudou | Verifique a conexão; saia e entre de novo; veja os logs |
| “Nunca atualizado” | Nenhum refresh bem-sucedido ainda | Faça login e clique em atualizar |
| Lista vazia | Conta sem dispositivos ou Buscar desativado | Confira a conta e o Buscar no iCloud |
| Mapa vazio | Nenhum dispositivo reporta localização | Normal para Macs sem Wi-Fi/localização ou aparelhos desligados |
| Keychain pede senha / acesso negado | Assinatura ad-hoc mudou após rebuild | O app tenta substituir o item automaticamente; se ainda falhar, rode `security delete-generic-password -s dev.lucascarvalho.BatteryWidget.session -a icloud` e faça login de novo |
| Bateria “—” | Dispositivo não reporta nível | Normal para alguns acessórios e aparelhos offline |
| Item sumiu da barra | Barra cheia ou app fechado | Reabra o app; ajuste a barra de menus |
| `swift: command not found` | Command Line Tools ausentes | `xcode-select --install` |
| Build falha em `codesign` | Bundle em local somente leitura | Compile em uma pasta gravável e rode `make clean && make app` |

### Ver logs

```bash
log stream --predicate 'subsystem == "dev.lucascarvalho.BatteryWidget"' --level debug
```

Os logs mostram o status HTTP de `validate`/`refresh` e os nomes (nunca os valores) dos cookies
armazenados. Isso ajuda a distinguir sessão expirada de bloqueio temporário da Apple.

### Apagar a sessão e começar do zero

```bash
security delete-generic-password \
  -s dev.lucascarvalho.BatteryWidget.session -a icloud 2>/dev/null || true
rm -rf "$HOME/Library/Application Support/BatteryWidget"
```

Depois reabra o app.

---

## Desenvolvimento

### Estrutura

```
battery-widget/
├── Package.swift
├── Sources/
│   ├── BatteryWidget/           # AppKit + SwiftUI (janelas, painel, menu bar)
│   │   ├── AppDelegate.swift
│   │   ├── PanelController.swift
│   │   ├── PanelView.swift
│   │   ├── LoginWindowController.swift
│   │   ├── SettingsView.swift
│   │   ├── StatusItemController.swift
│   │   ├── DeviceStore.swift
│   │   ├── AppSettings.swift
│   │   ├── LoginItem.swift
│   │   └── Formatting.swift
│   └── BatteryWidgetCore/       # modelos, Keychain, Find My, cache
│       ├── Models.swift
│       ├── FindMyClient.swift
│       ├── DeviceMapper.swift
│       ├── SessionStore.swift
│       ├── SnapshotStore.swift
│       └── RefreshCoordinator.swift
├── Resources/
│   ├── Info.plist
│   ├── AppIcon.icns
│   ├── en.lproj/Localizable.strings
│   └── pt-BR.lproj/Localizable.strings
├── Tests/BatteryWidgetCoreTests/
├── scripts/
│   ├── build-app.sh
│   ├── battery-widget
│   ├── make-icon.sh
│   └── make-icon.swift
├── Formula/battery-widget.rb
├── Makefile
└── README.md
```

### Testes

```bash
make test
# ou
swift test
```

Os testes cobrem o mapeamento do Find My: bateria fracionária/percentual, estados
desconhecidos, tipos de dispositivo, coordenadas `0,0`, timestamps e cookies.

### Adicionar um idioma

1. Crie `Resources/xx.lproj/Localizable.strings` com as mesmas chaves de `en.lproj`.
2. Adicione `xx` em `CFBundleLocalizations` no `Resources/Info.plist`.
3. Rode `make app`.

### Notas de implementação

- Swift 6 com concorrência estrita; a UI é `@MainActor` e o refresh é um `actor`.
- Ciclo de vida AppKit puro (`NSApplication` + `AppDelegate`), sem `SwiftUI.App` scenes.
- Sem dependências externas; só Foundation, AppKit, SwiftUI, WebKit e MapKit.
- O endpoint do Find My e o payload ficam em `FindMyClient.swift`.
- `scripts/build-app.sh` é a única fonte de verdade do bundle final.

### Contribuindo

Pull requests são bem-vindos. Mantenha o escopo: sem contas pagas, sem telemetria, sem
dependências pagas, sem WidgetKit/iOS. Se o protocolo do Buscar mudar, inclua fixtures
anonimizadas em `Tests/`.

---

## Distribuição gratuita

Este projeto foi desenhado para custar **zero**:

| Caminho | Custo | Funciona? |
|---|---|---|
| Build local + `make install` | R$ 0 | ✅ |
| Fórmula Homebrew source-build | R$ 0 | ✅ (requer tag + SHA) |
| Cask com binário pronto | R$ 0 | ❌ Gatekeeper bloqueia; Homebrew desabilita casks que falham |
| Notarização | Developer ID pago | ❌ |
| WidgetKit no macOS | App Group + time pago | ❌ |
| App iOS/iPadOS distribuível | Conta paga ou 7 dias | ❌ |
| App Store | Conta paga | ❌ |

Por isso o “widget” é um `NSPanel`: ele evita App Groups, sandbox e assinatura de time. A
distribuição principal é **compilar na máquina do usuário**, então o binário não nasce com
quarentena e o Gatekeeper não bloqueia.

---

## English

A macOS floating panel that shows battery level and current/last known location for every
device in your Apple Account, using the private Find My web service.

**Requirements:** macOS 14+, Xcode Command Line Tools, an Apple Account with Find My enabled.

**Build and install:**

```bash
git clone https://github.com/EspetoRx/battery-widget.git
cd battery-widget
make app                 # build/BatteryWidget.app
make install             # copies to /Applications
open /Applications/BatteryWidget.app
```

Or run it in place with `make run`.

**Login:** sign in on Apple's iCloud page with your password and 2FA. Passkeys do not work
inside `WKWebView`; choose “Use Password” if offered. The app never sees your password and
stores only the session cookies, in the Keychain.

**Caveats:** Find My is an unofficial Apple service and may change or break. When Apple rotates
the Find My host or returns a transient `421/450`, the app revalidates and retries once before
asking you to sign in again. The app is ad-hoc signed, not notarized, and not sandboxed. It is
not a WidgetKit widget and there is no iOS or App Store build. After rebuilding, macOS may
require you to sign in again. Use at your own risk.

**Homebrew:** `Formula/battery-widget.rb` is a source-build template. It needs a `v1.0.0` tag
and a matching SHA-256 before `brew install --formula ./Formula/battery-widget.rb` works.

---

## Licença

MIT. Veja [LICENSE](LICENSE).

O BatteryWidget não é afiliado à Apple. Apple, iCloud, Find My e os nomes dos dispositivos são
marcas da Apple Inc.

**Use por sua conta e risco.** O Buscar é um serviço privado e não documentado; a Apple pode
alterá-lo ou bloqueá-lo a qualquer momento.
