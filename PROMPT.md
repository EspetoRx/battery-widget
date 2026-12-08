# Prompt — BatteryWidget (painel flutuante macOS, 100% gratuito)

> **Como usar:** implemente de ponta a ponta, sem fases e sem milestones. Este brief assume
> custo zero: nenhum Apple Developer Program, nenhuma notarização, nenhum serviço pago.
> O app é macOS-only e o "widget" é um painel flutuante nativo (`NSPanel`), não WidgetKit.

---

## 1. Objetivo

Construir um app macOS que:

1. faz login na Apple Account via iCloud web (`WKWebView`, com 2FA);
2. lê, pela conta, todos os dispositivos e suas baterias (Find My);
3. mostra a localização atual ou a última localização registrada, com horário, precisão e
   indicação de dado obsoleto;
4. exibe tudo em um **painel flutuante de desktop** sempre visível (opcional), arrastável,
   redimensionável, com lista de dispositivos e mapa interativo;
5. tem um ícone na menu bar para mostrar/ocultar o painel, atualizar e abrir ajustes;
6. é distribuído gratuitamente por uma **fórmula Homebrew que compila na máquina do
   usuário** — sem cask, sem notarização, sem Developer ID.

O painel é o "widget": compacto, com cantos arredondados, material translúcido, sombra e
comportamento de janela flutuante. Ele não é um widget do sistema; é um painel real, o que
permite mapa interativo e não exige App Group, sandbox ou assinatura de time.

---

## 2. Caminho gratuito (pesquisa)

### 2.1 O que é possível de graça

| Item | Como |
|---|---|
| Desenvolvimento | Swift 6 + SwiftUI/AppKit + Command Line Tools (grátis) |
| Build | SwiftPM (`swift build`), sem Xcode completo |
| Assinatura | ad-hoc (`codesign --force --deep --sign -`) |
| Distribuição | fórmula Homebrew que compila o código na máquina do usuário |
| Updates | `brew upgrade` |
| Login na Apple | `WKWebView` no iCloud.com; nenhuma conta paga necessária |
| Repositório/releases | GitHub gratuito |

**Por que a fórmula funciona sem notarização:** o Homebrew baixa o código-fonte e compila
localmente. O binário resultante não nasce com o atributo de quarentena, então o Gatekeeper
não bloqueia. Não há Developer ID, provisioning profile, App Group nem validade de 7 dias.
O app é assinado ad-hoc apenas para o macOS aceitar o bundle e o Keychain.

### 2.2 O que não é possível de graça

| Item | Motivo |
|---|---|
| Cask com binário pronto | desde 01/09/2026 o Homebrew desabilita casks que falham no Gatekeeper; `--no-quarantine` foi removido |
| Notarização | exige Developer ID (Apple Developer Program pago) |
| WidgetKit no macOS | widget extension é sandboxed e exige App Group autorizado por assinatura de time; ad-hoc não carrega esse entitlement |
| App iOS/iPadOS distribuível | fora do próprio dispositivo, só com conta paga (TestFlight/App Store); Personal Team expira em 7 dias |
| App Store | conta paga |
| Sparkle com app assinado | não é necessário; `brew upgrade` resolve |

**Conclusão:** o caminho gratuito e estável é **painel flutuante + SwiftPM + fórmula
Homebrew source-build + assinatura ad-hoc**. Nada de WidgetKit, App Groups, iOS ou cask.

### 2.3 Alternativas gratuitas (secundárias)

- **GitHub Releases com código + `make install`**: o usuário compila localmente; mesma
  lógica da fórmula, sem Homebrew.
- **MacPorts/Nix**: também compilam da fonte; úteis para quem não usa Homebrew.
- **Binário pré-compilado baixado**: gratuito, mas o Gatekeeper bloqueia na primeira
  execução e a experiência é ruim; não é o caminho principal.

---

## 3. Escopo

1. **Login/logout** na Apple Account via `WKWebView`, com 2FA, sessão persistente e
   tratamento de expiração.
2. **Lista de dispositivos** da conta: nome, modelo, tipo, bateria (%), carregando,
   localização, última atualização.
3. **Mapa interativo** com todos os dispositivos que têm localização; seleção; precisão;
   horário; selo de "última localização conhecida".
4. **Painel flutuante** de desktop com lista + mapa + detalhe do dispositivo.
5. **Menu bar** com bateria do dispositivo crítico e menu de ações.
6. **Ajustes**: conta, intervalo de refresh, tamanho/opacidade/sempre no topo do painel,
   iniciar no login, idioma, versão e aviso sobre API não oficial.
7. **pt-BR e en.**

Fora do escopo: notificações de bateria baixa, histórico/gráficos, iOS/iPadOS, WidgetKit,
App Groups, providers locais (Bluetooth/IOKit), App Store, Sparkle.

---

## 4. Login e Find My

### 4.1 Login

- Abra uma janela `WKWebView` (480×640) carregando `https://www.icloud.com/`.
- Use `WKWebsiteDataStore.default()` (não efêmero) e User-Agent de Safari desktop.
- O usuário faz login e 2FA na página da Apple; o app **não vê a senha**.
- Considere autenticado quando os cookies tiverem `X-APPLE-WEBAUTH-USER` e
  `X-APPLE-WEBAUTH-TOKEN` (e, se presente, `X-APPLE-WEBAUTH-HSA-TRUST`).
- Extraia os cookies com `WKWebsiteDataStore.default().httpCookieStore.getAllCookies`.
- Guarde o JSON de cookies no Keychain (serviço `dev.lucascarvalho.BatteryWidget.session`,
  conta `icloud`), com `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`.
- Nunca grave cookies/senha em `UserDefaults`, arquivo plaintext ou log.
- "Sair" apaga o item do Keychain e limpa o `WKWebsiteDataStore`.

> **Caveat de assinatura ad-hoc:** cada rebuild/`brew upgrade` muda a assinatura. O macOS
> pode negar acesso ao item antigo do Keychain. Trate `errSecAuthFailed`/
> `errSecInteractionNotAllowed` limpando a sessão e pedindo login de novo; nunca faça
> fallback para arquivo plaintext.

### 4.2 Chamadas

1. `POST https://setup.icloud.com/setup/ws/1/validate`
   - Headers: `Origin: https://www.icloud.com`, `Referer: https://www.icloud.com/`,
     `Content-Type: application/json`, User-Agent Safari, cookies.
   - Body: `null`.
   - Resposta: `webservices.findme.url` e `dsInfo.dsid`.
2. `POST {findme}/fmipservice/client/web/refreshClient`
   - Body:
     ```json
     {"clientContext":{"fmly":true,"shouldLocate":true,"selectedDevice":"all","deviceListVersion":1}}
     ```
   - Se a API exigir inicialização, chame antes `.../initClient` com `clientContext`
     completo (`appName`, `appVersion`, `clientName`, `deviceUDID`, `osName`, `osVersion`,
     `productType`, `buildVersion`).
3. Em `401`, `421` ou `450`: limpar sessão e pedir login; `450` normalmente exige sign-in
   completo.

Referência de protocolo: `pyicloud` (`FindMyiPhoneServiceManager`). **Valide com uma conta
real** antes de escrever os parsers e salve respostas anonimizadas em `Tests/Fixtures/`.

### 4.3 Campos

| Campo Find My | Uso |
|---|---|
| `id` | identificador estável |
| `name`, `deviceDisplayName`, `deviceModel`, `rawDeviceModel` | nome e ícone |
| `deviceClass`, `thisDevice` | tipo e destaque do dispositivo atual |
| `batteryLevel` | `0...1`; ×100; `nil`/`-1` = desconhecido |
| `batteryStatus` | `Charging`, `NotCharging`, `Unknown` |
| `location.latitude`, `location.longitude` | mapa |
| `location.timeStamp` | epoch em ms |
| `location.horizontalAccuracy` | precisão em metros |
| `location.isOld`, `location.locationFinished` | última localização / estado |
| `locationEnabled` | se o dispositivo reporta localização |

Nunca transforme "sem dado" em `0%`. Nunca invente localização. Se `location` for `null`,
mostre "Localização indisponível" e o motivo.

---

## 5. Modelo de dados

```swift
enum DeviceKind: String, Codable, Sendable {
    case mac, iphone, ipad, watch, airpods, headphones
    case mouse, keyboard, trackpad, appleTV, homePod, other
}

struct DeviceLocation: Codable, Sendable, Equatable {
    var latitude: Double
    var longitude: Double
    var timestamp: Date
    var horizontalAccuracy: Double?
    var isOld: Bool
}

struct AppleDevice: Identifiable, Codable, Sendable {
    let id: String
    var name: String
    var model: String
    var kind: DeviceKind
    var battery: Int?          // 0...100; nil = desconhecido
    var isCharging: Bool?
    var location: DeviceLocation?
    var locationEnabled: Bool
    var isCurrentDevice: Bool
    var lastFetched: Date
}

struct DeviceSnapshot: Codable, Sendable {
    var devices: [AppleDevice]
    var fetchedAt: Date
    var accountName: String?   // mascarado em logs
}
```

---

## 6. Arquitetura

- Swift 6, strict concurrency, SwiftUI + AppKit, macOS 14+.
- **SwiftPM**, sem `.xcodeproj`: um executável `BatteryWidget` + biblioteca
  `BatteryWidgetCore` + testes.
- Ciclo de vida **AppKit** (não SwiftUI `App` scenes): `@main` com
  `NSApplication.shared`, `AppDelegate`, `NSStatusItem`, `NSPanel` e `NSHostingView`.
  Isso evita dependência de cenas/Info.plist gerados pelo Xcode.
- Sem sandbox, sem entitlements, sem App Group. O app é não-sandboxed por design; a
  assinatura é ad-hoc.
- Componentes:
  - `AppDelegate` — status item, painel, janela de login, janela de ajustes;
  - `PanelController` — `NSPanel` flutuante e persistência de frame;
  - `ICloudWebAuthenticator` — `WKWebView` + extração de cookies;
  - `SessionStore` — Keychain;
  - `FindMyClient` — `validate`, `initClient`, `refreshClient`;
  - `DeviceMapper` — Find My → `AppleDevice`;
  - `DeviceStore` — `@Observable`, estado da UI e cache;
  - `RefreshCoordinator` — actor, timeout de 20 s, sem chamadas concorrentes;
  - `LoginItem` — LaunchAgent em `~/Library/LaunchAgents`;
  - `Localizer` — `Localizable.strings` en/pt-BR.
- Refresh: ao abrir, ao mostrar o painel, botão explícito, timer configurável (mínimo 60 s)
  e ao acordar (`NSWorkspace.didWakeNotification`).
- Cache: último `DeviceSnapshot` em
  `~/Library/Application Support/BatteryWidget/snapshot.json` (0600) para abrir offline;
  credenciais nunca nesse arquivo.
- Após refresh bem-sucedido, atualizar `DeviceStore` e o painel. Sem `WidgetCenter`.

### Estrutura

```
battery-widget/
├── Package.swift
├── Sources/
│   ├── BatteryWidget/          # AppKit + SwiftUI views
│   └── BatteryWidgetCore/      # auth, Find My, modelos, storage
├── Resources/
│   ├── Info.plist
│   ├── AppIcon.icns
│   └── {en,pt-BR}.lproj/Localizable.strings
├── Tests/BatteryWidgetCoreTests/
│   └── Fixtures/
├── scripts/
│   ├── build-app.sh            # swift build + bundle + codesign ad-hoc
│   ├── battery-widget          # wrapper que abre o app
│   └── install-login-item.sh
├── Formula/battery-widget.rb
├── Makefile
├── README.md
└── LICENSE
```

---

## 7. Painel flutuante

- `NSPanel` com `styleMask` `[.nonactivatingPanel, .borderless, .resizable]`,
  `level = .floating`, `collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]`,
  `isMovableByWindowBackground = true`, `hidesOnDeactivate = false`,
  `becomesKeyOnlyIfNeeded = true`, `isOpaque = false`, `backgroundColor = .clear`,
  `hasShadow = true`.
- Cantos arredondados (18 pt), fundo `NSVisualEffectView`/`.ultraThinMaterial`, borda sutil.
- Tamanho padrão 360×540; presets Pequeno/Médio/Grande; mínimo 320×420; frame salvo em
  `UserDefaults` e limitado à tela visível.
- Arrastar pelo fundo; lembrar posição; não roubar foco ao abrir; aparecer em todos os
  espaços; opção "sempre no topo" (liga/desliga).
- Conteúdo:
  - Cabeçalho: título, conta mascarada, botão atualizar, engrenagem, fechar.
  - Lista de dispositivos agrupada por tipo; linha com ícone, nome, barra + %, raio de
    carregando, resumo da localização ("São Paulo · há 12 min") e selo "desatualizada".
  - Mapa interativo (altura ~200 pt) com anotações; tocar seleciona e centraliza; detalhe
    do selecionado com bateria, estado, precisão, horário e "Abrir no Mapas".
  - Rodapé: "Atualizado há X" + botão "Atualizar".
- Estados: não logado, sessão expirada, carregando, erro de rede/API, conta sem devices.
- Acessibilidade: labels de VoiceOver, contraste, suporte a modo escuro e "Reduzir
  movimento".

### Menu bar

- `NSStatusItem` com SF Symbol de bateria + percentual do device crítico (configurável).
- Clique esquerdo: mostra/oculta o painel. Clique direito: menu com Atualizar, Ajustes,
  Sair.
- Cores: verde > 40%, amarelo 20–40%, vermelho < 20%.

### Ajustes

- Conta (e-mail mascarado, sair), intervalo de refresh, dispositivo exibido na menu bar,
  tamanho/opacidade/sempre no topo do painel, iniciar no login, idioma, versão, aviso de
  API não oficial e link para o README.
- "Iniciar no login": escreve/remove
  `~/Library/LaunchAgents/dev.lucascarvalho.BatteryWidget.plist` apontando para o binário
  atual e usa `launchctl bootstrap/bootout gui/$UID`. Não exige admin.

---

## 8. Distribuição gratuita

### 8.1 Fórmula Homebrew (principal)

Tap `homebrew-battery-widget`, fórmula `Formula/battery-widget.rb`:

```ruby
class BatteryWidget < Formula
  desc "Battery and last known location for every device in your Apple Account"
  homepage "https://github.com/SEU_USUARIO/battery-widget"
  url "https://github.com/SEU_USUARIO/battery-widget/archive/refs/tags/v1.0.0.tar.gz"
  sha256 "COLOQUE_O_SHA256"
  license "MIT"

  depends_on macos: ">= :sonoma"

  def install
    system "./scripts/build-app.sh"
    prefix.install "build/BatteryWidget.app"
    bin.install "scripts/battery-widget"
  end

  def caveats
    <<~EOS
      Abra o painel com:
        battery-widget

      O app é compilado na sua máquina e assinado ad-hoc. Não usa Developer ID,
      notarização, App Group nem WidgetKit. Atualize com:
        brew upgrade battery-widget
    EOS
  end
end
```

Instalação:

```bash
brew install --formula SEU_USUARIO/tap/battery-widget
battery-widget
```

Atualização:

```bash
brew upgrade battery-widget
```

A fórmula **não** instala um binário pronto e **não** é um cask. Ela compila na máquina do
usuário, o que dispensa notarização e evita o Gatekeeper. O app fica em
`$(brew --prefix)/opt/battery-widget/BatteryWidget.app`; o wrapper `battery-widget` abre.

### 8.2 Build script

`scripts/build-app.sh`:

1. `swift build -c release --product BatteryWidget` com cache/scratch dentro do diretório
   do projeto (compatível com o sandbox do Homebrew);
2. cria `build/BatteryWidget.app/Contents/{MacOS,Resources}`;
3. copia o executável, `Info.plist`, `AppIcon.icns` e os `.lproj`;
4. `codesign --force --deep --sign - build/BatteryWidget.app`;
5. valida com `codesign --verify --deep --strict` e `plutil -lint`.

`Info.plist` mínimo:

```xml
<key>CFBundleIdentifier</key><string>dev.lucascarvalho.BatteryWidget</string>
<key>CFBundleName</key><string>BatteryWidget</string>
<key>CFBundleExecutable</key><string>BatteryWidget</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
<key>NSPrincipalClass</key><string>NSApplication</string>
```

### 8.3 Instalação direta (sem Homebrew)

```bash
git clone https://github.com/SEU_USUARIO/battery-widget.git
cd battery-widget
make install   # build + ad-hoc sign + ~/Applications/BatteryWidget.app
```

O `Makefile` deve reutilizar `scripts/build-app.sh` e instalar em `~/Applications` com
`ditto`. Também deve oferecer `make run`, `make test` e `make uninstall`.

### 8.4 Limites que o README deve dizer

- API não oficial do Find My; pode quebrar e o uso é por conta e risco.
- Sem notarização: o app é ad-hoc; se for copiado por download/AirDrop, o Gatekeeper pode
  bloquear. Instalado via Homebrew/build local, não.
- Sem WidgetKit, sem iOS, sem App Store.
- Após `brew upgrade`, o Keychain pode exigir login de novo por causa da assinatura
  ad-hoc.
- Nenhum serviço pago é necessário.

---

## 9. Segurança e privacidade

- Senha nunca é digitada no app; o login acontece no domínio da Apple dentro do WKWebView.
- Cookies são bearer tokens: Keychain, `ThisDeviceOnly`, sem logs e sem backup em nuvem.
- Nenhuma chamada para servidor próprio. Nenhum analytics, crash reporting ou telemetria.
- Logs com `os.Logger` e `privacy: .private` para nomes, IDs, coordenadas e cookies.
- "Sair" apaga cookies do Keychain, limpa o `WKWebsiteDataStore` e oferece apagar o snapshot
  local.
- README com aviso de API não oficial, risco de quebra/bloqueio da conta e uso por conta e
  risco.
- O app é não-sandboxed; deixe isso explícito no README e mantenha o código aberto.

---

## 10. Critérios de aceite

1. `brew install --formula ...` compila com Command Line Tools, instala e
   `battery-widget` abre o painel sem aviso do Gatekeeper.
2. Login real com 2FA funciona; sessão persiste; "Sair" limpa tudo; sessão expirada pede
   login sem crash.
3. Lista mostra todos os devices da conta, com bateria quando disponível e "desconhecida"
   quando não.
4. Mapa mostra localização atual ou última conhecida, com horário, precisão e selo de
   desatualizada.
5. Painel flutuante: arrasta, redimensiona, lembra posição, fica sempre no topo (opcional),
   aparece em todos os espaços e não rouba foco.
6. Menu bar mostra a menor bateria e alterna o painel; ajustes persistem; iniciar no login
   funciona via LaunchAgent.
7. `brew upgrade` reconstrói e o app continua abrindo (com eventual re-login).
8. Nenhum dado sensível em log, `UserDefaults` ou arquivo plaintext.
9. README (en + pt-BR) explica o caminho gratuito, as limitações e o risco da API.

---

## 11. Regras para o agente

1. **Nada de custo:** não introduza Developer ID, notarização, App Store, TestFlight,
   serviços pagos, dependências pagas ou contas.
2. **Nada de WidgetKit, App Groups, sandbox, entitlements ou iOS.** O "widget" é o painel
   `NSPanel`.
3. **Nada de cask.** A distribuição é fórmula Homebrew source-build + `make install`.
4. Valide o protocolo do Find My com uma conta real antes dos parsers; salve fixtures
   anonimizadas.
5. Não invente campos/endpoints; trate ausência de dado como desconhecido, nunca como zero.
6. Um erro de rede/API não pode derrubar o app nem apagar o último snapshot bom.
7. Não peça, armazene ou logue a senha da Apple; não tente burlar 2FA ou o Gatekeeper.
8. O build precisa funcionar só com Command Line Tools (sem Xcode completo). Teste
   `swift build` em um ambiente limpo.
9. Código e comentários em inglês; README em inglês com seção pt-BR; conversa em português.
10. Commits pequenos e temáticos (`feat:`, `fix:`, `chore:`).
11. Sem milestones: implemente o escopo completo e entregue funcionando.

---

## 12. Dúvidas bloqueantes permitidas

- Qual usuário/organização do GitHub usar nos dois repositórios?
- O app deve ser open source (MIT) desde o início?
- Nome final: `BatteryWidget` ou outro?
