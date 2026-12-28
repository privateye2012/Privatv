# JIMMY

<img src="assets/jimmy-logo.png" width="120" alt="JIMMY">

O melhor amigo dos filmes e séries.

Centro multimédia leve para TV boxes Linux (feito a pensar na **T95 mini com Allwinner H6**) e para qualquer PC.
Filmes e séries com as **mesmas extensões do Stremio**, **TV em direto** com listas M3U e guia de programação, e um **comando no telemóvel**.

## O que tem

- **Extensões do Stremio**: cola o endereço `…/manifest.json` de qualquer extensão do Stremio e ela funciona igual (catálogos, detalhes, fontes, legendas). A Cinemeta e a OpenSubtitles v3 já vêm instaladas.
- **Capas, títulos, sinopses e trailers em português** através do TMDB (pt-PT, depois pt-BR dobrado, depois inglês). Precisa de uma chave gratuita do TMDB.
- **TV em direto**: com as **tuas** listas M3U (a app não traz nenhum canal), grupos, logótipos, guia "agora / a seguir" (XMLTV, incluindo `.gz`) e mudança de canal com ↑/↓ ou CH+/CH−.
  - **Abre no último canal** que viste: é só carregar em OK.
  - **Canais favoritos**: na lista, → leva a «☆ Favorito»; os favoritos ganham ★ e um grupo próprio no topo.
  - **Grelha**: ao lado de «Favorito», «▦ Grelha» mostra todos os canais do grupo nas próximas 3 horas. ↑↓ mudam de canal, ←→ de programa, OK vê o canal e Voltar regressa à lista.
- **Reprodutor mpv** integrado, com aceleração por hardware quando existe, um modo "máquina fraca", legendas das extensões, escolha de faixas de áudio e legendas, e "continuar a ver".
- **Comando no telemóvel**: abre `http://IP-da-box:8080` no telemóvel (na mesma rede) e escreve o PIN que aparece na TV. Parece uma app: **Comando** (setas, touchpad, volume, canais, escrever e falar), **Ver** (procurar, géneros, continuar a ver, favoritos, «Pergunta ao Jimmy»), **Extensões** e **Definições**. Em cada filme ou série, **Ver na TV** abre-o logo na box com a melhor fonte (sem lista de fontes) e aparece o cartão **Na TV** com pausa, avançar/recuar, próximo episódio e parar; enquanto o filme carrega, esse ecrã passa a comando do jogo do Jimmy. A página Comando cabe sempre no ecrã do telemóvel, sem scroll. O botão voltar do telemóvel anda entre páginas e só sai do site se carregares duas vezes. Dá para pôr no ecrã inicial do telemóvel (Adicionar ao ecrã principal).
- Funciona só com **comando da box, teclado ou o comando no telemóvel**: não há ponteiro do rato, e um rato ligado não faz nada (para trabalhar num computador: `PRIVATV_MOUSE=1`).
- Interface em **português, inglês, espanhol e francês**, com tamanho ajustável e animações que se podem desligar.
- **Sem login por agora**: todos os dados (definições, extensões, favoritos, progresso) ficam num perfil local, já organizado para receber contas mais tarde.

## Instalar na box (Armbian)

```bash
git clone https://github.com/privateye2012/Privatv.git
cd Privatv
sudo ./deploy/install.sh
```

O script instala as dependências, descarrega a app já pronta, deteta a saída HDMI e põe a PrivaTV a arrancar sozinha com a box. Não precisa de ambiente gráfico.

A app já pronta existe para boxes de 64 bits (arm64) com Ubuntu 24.04 ou 26.04 e Debian 12 ou 13 (é feita pelo GitHub em cada versão: `.github/workflows/box.yml`). Noutros sistemas, ou com alterações feitas na pasta, o script compila-a na box, o que pode demorar mais de uma hora. Para compilar à força: `sudo PRIVATV_COMPILE=1 ./deploy/install.sh`.

Atualizações: a app vê sozinha no GitHub se há uma versão nova (30 s depois de arrancar e depois de 6 em 6 horas) e mostra um aviso com **Atualizar agora**. Instala-se em poucos minutos e a app reinicia no fim. Também se pode procurar em Definições → Sobre → Procurar atualizações. Enquanto isso podes continuar a ver. Se alguma coisa falhar, ou se a versão nova não abrir, a box fica na versão de antes.

Para atualizar à mão:

```bash
sudo ./deploy/update.sh
```

### Com que permissões corre

A app corre com um utilizador próprio (`privatv`), que só chega ao ecrã, ao som, ao comando e à sua pasta (`/var/lib/privatv/home`). Não é root nem o pode voltar a ser; do sistema só pode pedir duas coisas: o Wi-Fi (nas Definições) e a atualização da app. Quem vinha de uma versão antiga não perde nada: na primeira vez, o que estava em `/root/.local/share/PrivaTV` é copiado para lá (e o original fica).

Se numa box a app não ficar aberta assim (aparelhos com permissões fora do normal), ao fim de duas tentativas abre como root, como antes, e volta a tentar da forma certa quando a box se liga outra vez ou há uma versão nova (`deploy/run.sh`; `journalctl -u privatv` diz qual foi).

### Vídeo pelo chip da box (Allwinner H6)

De origem, o ffmpeg do Ubuntu não sabe usar o descodificador de vídeo do H6 (Cedrus/Hantro) e o vídeo é todo feito pelo processador, o que aquece a box e engasga em HEVC. Este script compila uma vez o mesmo ffmpeg (6.1.1) com o suporte v4l2-request que o LibreELEC usa, e só a JIMMY passa a usá-lo:

```bash
sudo ./deploy/hwdec.sh            # 30 a 60 minutos na box, só uma vez
sudo ./deploy/hwdec.sh --remove   # voltar atrás
```

Depois, com Aceleração de vídeo em **Automática**, a JIMMY usa o chip (no leitor aparece «HW · drm» ou «HW · drm-copy»). Se a imagem ficar preta ou estranha, escolhe **Chip da box (cópia)** em Definições.

Comandos úteis:

```bash
journalctl -u privatv -f        # ver o registo
sudo systemctl restart privatv  # reiniciar a app
sudo systemctl stop privatv     # parar (volta o terminal ao ecrã)
```

## Android e Android TV

A mesma app, do mesmo código, também corre em **boxes Android TV, telemóveis e tablets**. Sempre que há alterações neste repositório, o GitHub compila a app para Android sozinho (`.github/workflows/android.yml`) e publica-a em **Releases** (`android-<número>`):

- `jimmy-armeabi-v7a.apk`: a maioria das boxes Android TV (mesmo com processador de 64 bits);
- `jimmy-arm64-v8a.apk`: telemóveis e boxes recentes. Na dúvida, experimenta primeiro a `armeabi-v7a`.

**Instalar:** na box Android, abre o link da Release (ou usa a app «Downloader»), descarrega o APK e instala (é preciso permitir «fontes desconhecidas»). Na TV aparece na fila de apps com o banner do JIMMY.

**Atualizações:** a app vê sozinha se há uma Release mais nova (como na box Linux) e, em Definições → Sobre → Procurar atualizações, descarrega-a e abre o instalador do Android. Tudo o que muda no Linux chega assim ao Android.

**Diferenças no Android:** o Wi-Fi, o Bluetooth e a saída de som são os do Android (não aparecem nas Definições) e o vídeo usa o descodificador do aparelho (MediaCodec). Os trailers tocam dentro da app com o leitor oficial do YouTube. **Ler QR** usa a câmara, só quando se pede. As sinopses que só existem em inglês são traduzidas por um serviço grátis com um limite por dia (ou pela IA que tenhas posto nas Definições), como na box.

**Chave de assinatura (uma vez só).** O Android só atualiza uma app assinada sempre com a mesma chave. Sem ela, o GitHub assina com uma chave temporária e publica a Release só como **teste**: dá para instalar, mas a app não a encontra em «Procurar atualizações» nem a instala por cima. Para criar a chave, na box Linux:

```bash
cd ~/Privatv && ./android/make-key.sh
```

O script cria a chave em `~/.jimmy-android` e guarda-a nos segredos do repositório (`ANDROID_KEYSTORE_BASE64` e `ANDROID_KEYSTORE_PASSWORD`) com o teu token do GitHub (usa o que está no endereço do repositório, ou pede-o). Nada aparece no ecrã. A seguir manda o GitHub compilar uma versão assinada. A partir daí, a app no Android atualiza-se sozinha. A versão de teste que já estiver instalada tem de ser desinstalada uma vez, porque foi assinada com outra chave.

Guarda uma cópia de `~/.jimmy-android` num sítio seguro e **não a ponhas no repositório**: sem ela a app deixa de poder ser atualizada, e quem a tiver pode assinar versões como se fossem do JIMMY.

## Primeira configuração (pelo telemóvel)

1. Na TV vai a **Definições** (ou abre o menu lateral) e vê o endereço e o PIN do **Comando no telemóvel**.
2. No telemóvel abre esse endereço e escreve o PIN.
3. No separador **Configurar**:
   - cola a **chave do TMDB** (gratuita em themoviedb.org → Definições → API);
   - cola as tuas **listas M3U** (a app não traz canais; usa só listas a que tenhas direito) e, se quiseres, o endereço do **guia EPG**;
   - instala as **extensões** que usas no Stremio.

## Teclas

| Tecla | No menu | No reprodutor |
|---|---|---|
| Setas | Navegar | ←/→ avançar ou recuar · ↑/↓ mudar de canal (TV) |
| OK / Enter | Abrir | Pausa / mostrar controlos |
| Voltar / Esc | Voltar atrás; no Início, **duas vezes** fecha o JIMMY (Android; na box não) | Nos botões, esconde a barra; senão, sair |
| Menu / M | — | Áudio e legendas |
| Espaço | — | Pausa |
| F11 | Ecrã inteiro | Ecrã inteiro |

## Torrents

**Vêm desligados.** Se as extensões só tiverem um título por torrent, a app diz isso e pergunta se os queres ativar, explicando antes o que significa: os torrents funcionam entre pessoas, por isso, enquanto vês, este aparelho também envia partes desse mesmo vídeo (e nada mais) a outras pessoas, que veem o endereço da tua ligação; e partilhar vídeos sem autorização dos donos dos direitos é ilegal. Ligam-se e desligam-se em **Definições → Torrents** (na TV e no comando do telemóvel). Desligados, a app não descarrega nem envia nada por torrent.

O motor é o da própria app (ver «Motor de torrents»); em Definições → Torrents pode pôr-se o endereço de outro servidor de streaming (o do Stremio, por exemplo). As fontes com ligação direta não precisam de nada disto.

## Testar num PC

```bash
sudo apt install qt6-base-dev qt6-declarative-dev libqt6opengl6-dev libmpv-dev cmake g++ \
     qml6-module-qtquick qml6-module-qtquick-controls qml6-module-qtquick-layouts \
     qml6-module-qtquick-window qml6-module-qtquick-templates qml6-module-qtqml-workerscript
cmake -B build && cmake --build build -j
./build/privatv --windowed
```

Para diagnosticar a reprodução: `PRIVATV_MPV_DEBUG=1 ./build/privatv --windowed`.

## Estrutura

```
src/            núcleo em C++ (extensões, TMDB, IPTV, mpv, comando do telemóvel)
qml/            interface (páginas e componentes)
i18n/           traduções
web/            página do comando do telemóvel
deploy/         instalação e atualização na box
```

## Ver em TVs sem a app (Hisense, Samsung, LG...)

Só na app do telemóvel ou tablet Android (a box e a Android TV já são a TV): abre um filme e carrega em
**Enviar para a TV**. O telemóvel e a TV têm de estar na mesma rede.

- **Leitor da própria TV** (DLNA): a maioria das smart TVs aparece sozinha na lista. As legendas vão dentro
  do filme; se a TV não o aceitar assim, vai como está, com elas ao lado, e a app lembra-se disso.
- **Navegador da TV**: abre nele o endereço que a app mostra. Navega-se com o comando da TV; os vídeos são
  reempacotados sem perder qualidade (sem voltar a codificar a imagem) e as legendas são desenhadas pela página.

## Assistente IA: «o que te apetece ver?»

Na Pesquisa (TV) ou no separador **Ver** do telemóvel escreve, ou dita com o 🎤 do teclado, o que te apetece, por exemplo «comédias dos anos 90 para ver em família», e carrega em **✨ Pedir à IA**. A IA sugere títulos e o JIMMY procura cada um nas tuas extensões: a lista aparece com capas, pronta a ver; os títulos que a IA inventar ou que não existam nas extensões ficam de fora.

O serviço escolhe-se em Definições → Assistente IA (ou no telemóvel, em Configurar, mais fácil para colar a chave):

- **Grátis, sem chave** (Pollinations): funciona logo, mas pode ser lento ou estar cheio.
- **Google Gemini**: grátis, com uma chave criada em aistudio.google.com/apikey.
- **Groq**: grátis, com uma chave criada em console.groq.com/keys.
- **DeepSeek**: pago (muito barato), chave em platform.deepseek.com.
- **Outro**: qualquer serviço compatível com a API da OpenAI (endereço, chave e modelo).

O texto que escreves é enviado ao serviço escolhido.


Na Pesquisar há, em pequeno, **Não sabes o que ver? Pergunta ao Jimmy**: escolhe-se, diz-se o que apetece e o Jimmy (o assistente) responde com 30 a 40 títulos que encaixam no pedido, quando os há (num pedido muito específico, só os que encaixam mesmo).

A pesquisa (na TV e no separador **Ver** do telemóvel) percebe se escreveste um nome («Inception») ou um pedido («comédias dos anos 90 para ver em família»): com um pedido, a IA entra sozinha e as sugestões dela aparecem primeiro, com os resultados normais por baixo. Também se pode falar: no telemóvel há o botão 🎤 na pesquisa e **🎤 Falar e procurar na TV** no Comando, que abre a Pesquisar na TV com o que disseste. Se o browser do telemóvel não deixar usar o microfone na página (alguns só o permitem em sites https), usa o 🎤 do teclado do telemóvel, que faz o mesmo.
## Capas com o teu estado

Cada capa mostra o que já fizeste com ela, só com o símbolo, sem botões: **♥** nos favoritos, **▶ A ver** com a barra de progresso no que estás a ver, e **✓** verde (capa um pouco mais escura) no que já viste até ao fim. Nas séries aparece **✓ 3 ep.** com os episódios vistos, e na lista de episódios cada episódio visto tem o seu ✓. Na página do filme ou série, **Marcar como visto** faz o mesmo à mão (e desfaz). Os vistos sincronizam com a conta, como os favoritos.

Por baixo das letras JIMMY, em pequeno, está **O meu perfil**: ao passar por lá, o Jimmy começa a correr no logótipo. Abre uma página que junta tudo: quem está a usar a box (conta ou convidado), três contadores (**▶ A ver**, **♥ Favoritos**, **✓ Vistos**) que servem de separadores, e por baixo a grelha de capas de cada um. É só escolher e carregar em OK para abrir.

A página do perfil mostra também:
- **Tempo a ver**: o total, o desta semana e quantos dias seguidos viste alguma coisa. Conta só o tempo em que o filme está mesmo a dar, e sincroniza com a conta.
- **Últimos 7 dias**: um gráfico de barras com o tempo de cada dia.
- **Jogo do Jimmy**: o nível, o recorde, os jogos jogados e os ossos apanhados; OK para jogar. O jogo abre com um cartão que explica as regras e mostra em cima o nível, as vidas, os pontos, o recorde e uma barra com os ossos que faltam.
- Ao descer para as capas, a parte de cima desliza para fora e fica mais espaço.

## Para ti: novos episódios, ver mais tarde e recomendações

- **Novos episódios**: no Início, as séries que segues (favoritas, a ver ou com episódios vistos) que tiveram um episódio novo nos últimos 30 dias, com a etiqueta «Novo · T2 E8». Desaparecem quando o vês.
- **Ver mais tarde**: na página de um título, ◷ junta-o à lista (fica também no perfil). Quando o começas a ver, passa para «Continuar a ver».
- **Porque viste X**: a seguir à primeira fila, títulos do mesmo género do último que viste, sem os que já viste. Funciona sem chave TMDB.

## Avisos: episódios novos

- **Episódio novo**: a box verifica sozinha, um pouco depois de ligar e depois de 6 em 6 horas, as séries que segues (favoritas, a ver ou com episódios vistos). Quando sai um episódio, aparece um aviso no canto da TV (nunca por cima de um filme: espera que acabe) e também no comando do telemóvel, se estiver aberto.
- No **Início**, enquanto houver avisos, aparece um sino pequeno no canto superior direito com o aviso mais recente (e «+2 avisos» se houver mais). Ponto vermelho = há avisos novos. Seta para cima a partir da primeira fila chega lá; OK abre os avisos. Nunca aparece durante um filme.
- Em **O meu perfil → Avisos** fica a lista: o que aconteceu, há quanto tempo, e em cada linha **Abrir** e **✕ Fechar** (esquerda/direita para escolher). Há também **Fechar todos**.
- Ao abrir o título de um aviso (do perfil ou de qualquer lado), a página dele diz «Saiu um episódio novo: T2 E8», e o aviso sai da lista sozinho.
- Os avisos seguem a conta, como a biblioteca.
- Em **Definições → Avisos** escolhe-se o que se quer: episódios novos das séries, o aviso no ecrã quando chega, o sino no Início e os avisos no comando do telemóvel. Cada um liga e desliga à parte; o que se desliga deixa de ser verificado e não aparece (os avisos guardados voltam se se ligar outra vez).

## Saltar intro

Num episódio, durante a intro aparece **⏭ Saltar intro**: OK salta para o fim dela, Voltar deixa-a correr. Em Definições → Reprodutor, «Saltar intros sozinho» salta sem perguntar.

As intros vêm da comunidade: no leitor, **Marcar intro** (na fila de botões) carrega-se uma vez quando ela começa e outra quando acaba («Fim da intro»). A marca fica na tua conta e, com sessão iniciada, é partilhada com todos; cada episódio usa o valor do meio de todas as marcas, para uma marca errada não estragar nada. Para isto funcionar é preciso publicar as regras novas de `config/firestore.rules` na consola do Firebase (coleção `intros`).

## Ver: sem escolher fontes

Num filme ou série há uma só ação, **▶ Ver** (por baixo diz o que vai dar: duração, ou o episódio e os minutos que faltam, com um anel do que já viste) (ou **Continuar · T2E5 · faltam 23 min**). O JIMMY procura as fontes de todas as extensões e começa logo a **melhor**, seja 4K, 1080p ou 720p. Se uma extensão for mais lenta e as outras ainda só tiverem fontes fracas, espera por ela uns segundos. A fonte com que viste da última vez começa primeiro.

**A melhor é a que tem melhor média**, não a de uma qualidade certa. Contam:
- a **imagem** neste ecrã (4K vale mais numa TV 4K) e o **tipo de gravação** (BluRay e WEB-DL valem mais);
- se **começa logo**: ligação direta, ou torrent com muitos seeders;
- se a **ligação aguenta**: o tamanho a dividir pela duração, comparado com a velocidade a que os filmes têm chegado aqui;
- se **este aparelho a consegue mostrar**: HEVC, 10-bit, 4K, AV1 e HDR, vistos no próprio Android (na box Linux, mais fraca, 4K e HEVC perdem pontos);
- como se tem portado a **extensão** de onde vem, e se a voz é só noutra língua (ITA, GERMAN...) que não escolheste.

O nome do filme, o tamanho («720 MB») e o fim do ficheiro (`.ts`) não contam para a qualidade. Cópias que se apresentam como gravadas numa sala de cinema, ou tiradas antes da estreia, não são mostradas nem abertas, venham de que extensão vierem.

**Se uma não abre**, passa à seguinte melhor, e as da extensão que falhou descem na lista. Se está só a demorar, a próxima é preparada entretanto e entra quando estiver pronta. Um vídeo de segundos no lugar do filme (o que os serviços pagos mandam quando a conta acabou ou ainda estão a descarregar) não conta como filme. Se nenhuma abrir, diz isso e **OK** tenta de novo.

Ao mudar de qualidade dentro do filme, **o filme continua** enquanto o JIMMY procura uma fonte que responda; só então muda, no mesmo ponto. Se nenhuma responder, fica a que estava e aparece um aviso.

**Qualidade**: em Definições → Reprodutor → **Qualidade predefinida** escolhes com que qualidade tudo abre (Automática, 4K, 1080p, 720p, SD); se não houver essa, começa a melhor das outras. Dentro do filme, o botão **Qualidade** muda só para esse filme. Se a ligação não aguenta (o vídeo pára várias vezes, ou mais de 20 s seguidos), o JIMMY passa sozinho para uma fonte mais leve, sem perder o ponto. Parar um instante depois de andar no filme é normal e não conta.

**Legendas**: no menu Legendas os botões estão em cima (Tamanho, **Acertar**, Automático) e a lista por baixo; legendas de outras línguas que venham dentro do vídeo ficam em «Outras línguas». **Acertar** é como no Stremio: o filme continua e aparece em cima `−  +0,3 s  +`; ← → mexem 0,1 s, ↑ ↓ 1 s, **OK** guarda, Voltar cancela.

**Destaque das legendas** (Definições → Reprodutor): Contorno ou **Contorno forte** (mais grosso e com sombra, lê-se melhor em cenas claras).

**Som para soundbar/receiver**: envia Dolby e DTS tal como estão pelo HDMI (liga só se tiveres soundbar ou receiver).

**Temperatura da box**: aparece em Definições, junto à versão. A partir de 80 °C, os torrents usam menos ligações para poupar o processador; a partir de 85 °C aparece um aviso.

**Teste de velocidade**: em Definições → Reprodutor, «Testar a velocidade da Internet» descarrega durante 8 segundos do servidor de testes da Cloudflare e mostra os Mbps. Depois aparece «Usar a qualidade recomendada» (4K a partir de 40 Mbps, 1080p a partir de 15, 720p a partir de 6).

**Arranque rápido**: o Início guarda a primeira página de cada fila e mostra-a logo ao abrir; quando chegam dados novos da Internet, a fila atualiza-se (mas não mexe na fila onde estás).

**Limpeza automática**: a cache de imagens fica limitada a 200 MB e a cache de sinopses recomeça quando passa de 4000 títulos. Se o disco tiver menos de 800 MB livres ao arrancar, as caches de imagens e de rede são apagadas (voltam a encher-se sozinhas).

**Vozes mais claras**: em Definições → Reprodutor (ou no botão **Áudio** dentro do filme) escolhes **Claras** — realça as falas e equilibra o som — ou **Noite**, que também baixa explosões e música alta. Só mexe no som e gasta menos de 1% do processador, por isso não afeta a imagem.

**Géneros**: em **Filmes** e **Séries** a primeira linha (sobe uma vez) tem os géneros — Todos, Ação, Comédia, Terror, Ficção científica… Escolhe um e todas as linhas passam a mostrar só esse género. Os nomes das categorias das extensões (Popular, Trending, Top Rated…) aparecem na tua língua.

**Durante o filme** nada pesa por trás: sincronização, atualizações e procura de TVs esperam; os menus escondidos já não se redesenham a cada gravação do progresso (atualizam-se uma vez no fim); o envio para outros utilizadores de torrents fica limitado a 256 KB/s para não travar a descarga; o mpv guarda no máximo ~110 MB de vídeo em memória no modo máquina fraca; e uns segundos depois de começar, o JIMMY devolve ao sistema a memória que os menus usaram.

**Temporizador** (botão ☾ na barra do filme): para o filme daqui a 15–120 min ou no fim do episódio/filme, guarda o ponto e volta ao menu.

**Imagem** (botão ao lado de Qualidade): o **formato** (Normal, **Encher** o ecrã sem barras pretas, ou Esticar), a **velocidade** (0,75× a 2×, com a voz no mesmo tom) e o que está a dar: resolução, HDR, imagens por segundo, som, fonte e se é o chip ou o processador a descodificar. Fica para os episódios que vierem a seguir. Por baixo do relógio vê-se a que horas acaba.

**Rede só para o filme**: enquanto vês, a box pára tudo o que gasta internet em fundo (atualizações, sincronização da conta, procura de TVs, torrents antigos) e retoma no fim.

**A seguir**: nos últimos 40 segundos de um episódio aparece no canto um cartão com o próximo (imagem, T1E6 e o nome) e uma contagem de 15 s. OK passa já; Voltar deixa-te ver os créditos. No fim, o próximo começa sozinho, sem sair do leitor, e o episódio que acabou fica com ✓. Enquanto o cartão está no ecrã, a box já procura as fontes do próximo e começa a ligar ao melhor torrent, por isso ele arranca quase de imediato. Em Definições → Reprodutor podes desligar **Passar sozinho ao episódio seguinte** (o cartão aparece na mesma, mas só avança com OK) e ligar **Perguntar se ainda estás a ver** ao fim de 2 a 8 episódios sem ninguém tocar no comando.

**Esconder spoilers** (Definições → Reprodutor): nas séries, a imagem dos episódios que ainda não viste aparece desfocada e a sinopse escondida.

**Movimento mais certo** (só na Android TV, Definições → Reprodutor): o ecrã passa para os 24, 25 ou 50 Hz do filme, se a TV os tiver, e volta ao normal no fim. Vem desligado: o ecrã fica preto um ou dois segundos ao começar e ao sair.

**Séries**: as temporadas estão na horizontal («3 temporadas · Temporada 1 · Temporada 2…») e por baixo os episódios em cartões, com imagem, nome e resumo em português (TMDB), duração de cada episódio e barra do que já viste. A página abre na temporada e no episódio onde ficaste (ou no primeiro que ainda não viste). Em cada episódio, ↓ chega ao **✓** para o marcar como visto.

Na box, os trailers (o do Início e o botão Trailer) tocam com o **yt-dlp**, que hoje precisa também do **Deno** para ler o YouTube; o `install.sh` instala os dois (e atualiza-os). Sem o Deno, a maior parte dos trailers não arranca.

Na página de um filme ou série, no canto superior direito estão só símbolos: **▷ Trailer**, **♡ Favorito**, **✓ Visto** e **✕ A ver**.

**Capas leves**: as capas nas linhas são pedidas no tamanho mais pequeno que os servidores oferecem e desenhadas um pouco abaixo do tamanho do ecrã, para a box andar pelos menus sem engasgar.

**Botões sem caixas**: em todo o lado os botões são só texto; o selecionado fica branco com uma linha por baixo que cresce.

## Legendas

Em Definições escolhes a **língua preferida** e uma **língua secundária**, que só entra quando não há legendas na preferida (por exemplo, inglês quando não há em português).

No leitor há dois botões separados, **Áudio** e **Legendas** (ao fechar o menu com Voltar, ficas outra vez no botão de onde vieste) (a tecla Menu abre as Legendas). Em Legendas → **Tamanho**, **A−** e **A+** diminuem e aumentam a letra na hora (de 50% a 250%); fica guardado para os próximos filmes e segue a conta. Legenda fora de tempo? Em Legendas → **Sincronizar legenda**:
- **Acertar automaticamente (pela voz)**: em até 15 segundos a box ouve o áudio à volta do ponto em que estás (vês o tempo a passar), e quando acerta fecha sozinha e volta ao filme. Se não tiver a certeza, diz que não conseguiu e deixa-te nos botões −1 s / +1 s. Ela ouve o áudio, vê onde há vozes e encaixa as falas da legenda. Também corrige legendas feitas para outra velocidade (23,976 / 24 / 25 fps), que se vão atrasando ao longo do filme. Funciona com as legendas das extensões; as que vêm dentro do vídeo acertam-se à mão.
- **−1 s, −0,1, +0,1, +1 s** para acertar à mão, e **0** para repor. Se a legenda aparece antes da voz, carrega em +; se aparece depois, carrega em −.

**Letra**: em Definições → Reprodutor, **Letra das legendas: Sempre direita** tira o itálico que muitas legendas trazem em todas as linhas (é a predefinição; «Como vem no ficheiro» mantém-no). Também escolhes o **tipo de letra** (Normal, Clássica, Máquina de escrever) e **negrito**. Quando a barra do leitor aparece, as legendas sobem para não ficarem por cima dela. A **altura** delas também se escolhe, e **Legendas só com as falas** tira as descrições para quem não ouve («[porta a bater]», «(risos)», «JOÃO:»). Em **Ativar legendas automaticamente**, «Se for preciso» só as liga quando o filme não fala a tua língua.

**Acertos da comunidade**: quando mudas de legenda, o acerto volta a 0 (cada legenda tem o seu). Se acertaste uma legenda (à mão ou pela voz), em Legendas aparece **⇪ Partilhar com a comunidade**: o acerto fica guardado para essa legenda **naquele ficheiro de vídeo** (o mesmo torrent, ou o mesmo nome de ficheiro), e quem escolher a mesma legenda com o mesmo vídeo recebe-o sozinho («Acerto da comunidade aplicado: +1,3 s (3 pessoas)»). Cada pessoa tem um voto e usa-se o valor do meio, por isso um acerto errado não estraga os outros. O teu próprio acerto tem sempre prioridade; se quiseres o da comunidade, há o botão **Usar**. Para partilhar é preciso sessão iniciada; para receber, não. Pode desligar-se em Definições → Acertos de legendas da comunidade.

> Quem já tinha a conta configurada: volta a colar `config/firestore.rules` em Firestore → Regras e publica (há uma regra nova, `subfixes`).

A **legenda que escolheste e o acerto** (atraso e velocidade) ficam guardados para esse filme ou episódio. Se fechares e voltares, está tudo como deixaste, incluindo «Nenhuma». Com sessão iniciada, segue a conta para os outros dispositivos.

## Extensões pelo telemóvel

No telemóvel, o separador **Extensões** mostra as que tens (remover, mudar a ordem, configurar) e as **extensões oficiais** (Cinemeta, OpenSubtitles, WatchHub e YouTube): um toque e fica instalada na box. Na TV, a página Extensões tem as mesmas em **Descobrir**. A lista está dentro da app e não vem de nenhum catálogo de fora, por isso a app nunca sugere extensões de terceiros. Qualquer outra extensão do Stremio instala-se colando o endereço (`…/manifest.json` ou `stremio://…`) no telemóvel ou na TV.

## Partilhar com um amigo

Em **Extensões** há dois botões, **Partilhar** e **Receber**. Em «Partilhar» escolhes o que vai, cada um com uma caixa (OK marca ou desmarca):

- **Extensões**;
- **Definições**: legendas (tamanho, cor, letra), línguas, qualidade predefinida, animações e sons. Nunca vão chaves, contas, PIN nem o que depende da box (aceleração de vídeo, som, cache);
- **Favoritos**;
- **O que tenho visto, como sugestões**: na JIMMY do amigo aparece no Início uma linha «Sugestões de *nome da tua box*».

**Com conta iniciada** aparece um **código de partilha** grande (8 letras, por exemplo `QB94-N6H4`), feito com o que marcaste; se mudares as caixas, o código muda. Dás o código ao teu amigo (de viva voz, por mensagem...) e ele, na JIMMY dele, vai a **Extensões → Receber** e escreve-o. Também pode ler o QR com a app JIMMY no telemóvel (`jimmytv://partilha/CÓDIGO`). Funciona **em qualquer casa** e o código vale **7 dias**; quem partilha não precisa de ter a JIMMY ligada.

Antes de entrar alguma coisa, na TV dele aparece «*Nome* quer partilhar contigo» com o que o código traz, também com caixas: ele escolhe o que quer e carrega em **Receber**.

**Sem conta** também há código de 8 letras, mas só funciona **na mesma rede Wi-Fi**: o amigo escreve-o em **Extensões → Receber** e a JIMMY dele procura a tua na rede. O QR abre uma página servida pela tua box, onde o amigo escolhe a JIMMY dele (aparece o mesmo pedido) ou, noutra casa, usa «Copiar as ligações» para colar no comando da JIMMY dele. Este código vale 30 minutos e só enquanto o ecrã da partilha estiver aberto.

O amigo **continua com o que já tinha**: só se juntam extensões e favoritos novos, e as definições só mudam se ele deixar a caixa marcada. Com sessão iniciada, fica também na conta dele. Extensões com dados pessoais no endereço (conta ou chave de um serviço) nunca são partilhadas.

> Quem já tinha a conta configurada: volta a colar `config/firestore.rules` em Firestore → Regras e publica (há uma regra nova, `shares`). Os códigos não se podem listar: só lê uma partilha quem sabe o código, e só o dono a pode apagar.

## O jogo do Jimmy enquanto o filme abre

Se o filme demorar a abrir, aparece um pequeno jogo de labirinto: com as setas guias o Jimmy atrás dos ossos e a fugir dos gatos. O labirinto é sempre diferente: muda em cada nível e em cada jogo. Os gatos só saem de casa quando começas a jogar e dão uns segundos de avanço. Os ossos dourados nos cantos assustam os gatos durante uns segundos, e aí é o Jimmy que os pode apanhar.

Quando o filme estiver pronto, aparece «O filme está pronto! Carrega OK para ver». O filme fica em pausa e vai carregando mais enquanto continuas a jogar. Carregas em OK quando quiseres. Se ninguém estiver a jogar, o filme entra sozinho. Nos canais de TV o jogo não aparece, porque as setas servem para mudar de canal.

Em **O meu perfil** há um cartão com o **nível** a que chegaste e o teu **recorde**. Com OK joga-se ali também, e Voltar sai. Cada jogo continua no nível a que chegaste. O nível e o recorde seguem a conta.

O Jimmy anda sem parar de casa em casa e vira exatamente onde carregas: se carregares na seta um instante depois de passar uma saída, ele volta a ela e vira; virar para trás é imediato. Quando come um **osso**, o Jimmy fica **maior** e os gatos ficam azuis e fogem. Os gatos têm orelhas, bigodes, olhos de gato e cauda a abanar. Durante o jogo, o nome do filme e o estado ficam numa barra fina em baixo; quando o filme está pronto, aparece por cima do tabuleiro (fora do jogo), a piscar, «▶ O filme está pronto! Carrega OK para ver».

## Arcada do Jimmy

No menu, **◆ Jogos**: quatro jogos com o Jimmy, só com as setas e o OK. Cada um tem 10 níveis, cada vez mais rápidos, e 3 vidas. Se acabares os 10 níveis, cada vida que sobra vale 500 pontos.

**Por defeito, a Arcada não usa a internet.** Os jogos correm na box, cada jogo tem um percurso diferente e o recorde de cada jogo fica guardado nesta box (no perfil). Não há ranking nem prémios, e nada vai para o Firebase.

**Ligar o ranking mais tarde (opcional).** Na consola do Firebase, no documento `config/public` (ver «Prémio, patrocinador e donativos»), cria o campo `ranking` do tipo *boolean* com o valor `true`. As boxes passam a mostrar o ranking em poucas horas (ou ao reiniciar), sem atualização. Para desligar, põe `false`. Tudo o que está descrito a seguir só se aplica com o ranking ligado.

- **Voa, Jimmy!**: OK (ou ↑) bate as asas para passar entre os troncos. A partir do nível 4 as aberturas mexem-se.
- **Corre, Jimmy!**: OK salta, e outra vez no ar dá um salto duplo; ↓ baixa-te por causa dos pássaros. Os ossos dourados lá no alto valem o triplo.
- **Chuva de Ossos**: ← → para apanhar os ossos e fugir dos chinelos. 10 seguidos dão bónus.
- **Jimmy na Neve**: ← → guiam o trenó entre árvores, pedras e bonecos de neve. Passar entre as bandeiras dá bónus.

**Ranking do mês.** Cada jogo tem um ranking por mês, onde fica o melhor resultado de cada pessoa. Na Arcada vês o 1.º de cada jogo, a tua posição, os 10 primeiros e os vencedores do mês passado. No fim do mês, o **1.º de cada jogo ganha o prémio do mês**, se houver um (ver «Prémio, patrocinador e donativos»). Durante o mês, **todos jogam o mesmo percurso** em cada jogo (a semente vem do mês), por isso só conta a perícia. Em caso de empate, ganha quem lá chegou primeiro. O nome no ranking é inventado (por exemplo «Cão Veloz 27») e pode ser mudado; o e-mail nunca aparece. Para entrar no ranking é preciso ter conta. Sem conta, os jogos funcionam e o recorde fica só na box.

**Rever qualquer jogada.** Cada jogo é guardado como «semente + teclas carregadas em cada instante». Dá para ver a jogada de qualquer pessoa exatamente como foi jogada: OK num nome do ranking, e OK durante a jogada acelera (1×, 2×, 4×). No fim, a app confirma se a jogada chega mesmo aos pontos que diz ter.

**Contra batota.** As regras do Firestore (`config/firestore.rules`) só aceitam:
- o mês atual (pela hora do servidor) e um dos quatro jogos;
- uma pontuação melhor do que a que a pessoa já tinha;
- números possíveis para o tempo jogado;
- a pontuação e a jogada gravadas juntas e iguais.

O que as regras não conseguem ver é se a jogada é verdadeira. Por isso, antes de dar o prémio, a app volta a jogar a jogada e verifica que chega exatamente a esses pontos. Se não chegar, recusa o prémio.

**Dar os prémios (admin).**
1. Publica as regras: Firebase → Firestore → Regras, cola `config/firestore.rules` e publica.
2. Torna-te admin: Firebase → Authentication, copia o teu *User UID*. Depois, em Firestore → Dados, cria a coleção `admins` com um documento cujo ID é esse UID (basta um campo qualquer, por exemplo `nota: "dono"`).
3. No início de cada mês, na Arcada:
   - escolhe o jogo, desce até «‹ Novembro» e carrega OK para ver o mês passado;
   - no 1.º lugar, carrega → e depois OK em **Dar prémio**.

A app verifica que a jogada foi feita no percurso desse mês e que chega exatamente aos pontos, grava o vencedor com o prémio do mês (só uma vez por jogo e por mês) e soma 1 a `members/<uid>.prizes`. Quem ganhou vê «Prémios ganhos» na Arcada. A entrega do prémio é feita por ti: o e-mail de quem ganhou está em Firebase → Authentication (procura pelo UID).

### Prémio, patrocinador e donativos

Tudo vem de um só documento, `config/public`, que só se muda na consola do Firebase (Firestore → Dados → coleção `config` → documento `public`). Todos os campos são texto e opcionais; o que não estiver preenchido não aparece. A app vai buscá-lo ao arrancar e de 6 em 6 horas.

| Campo | Para quê | Exemplo |
|---|---|---|
| `ranking` | *boolean*: liga o ranking mensal da Arcada (por defeito desligado) | `true` |
| `organizer` | Quem organiza a Arcada (aparece no regulamento) | `Nome Apelido` |
| `contact` | Contacto para dúvidas (regulamento) | `arcada@exemplo.pt` |
| `prize` | O prémio do mês para o 1.º de cada jogo. Vazio: «Só pela glória» | `Vale de 10 € na Loja X` |
| `sponsorName` | Nome do patrocinador | `Loja X` |
| `sponsorText` | Uma frase do patrocinador | `Brinquedos para cães, em Braga` |
| `sponsorUrl` | Link do patrocinador (aparece como QR) | `https://lojax.pt` |
| `sponsorUntil` | Último dia do patrocínio (depois desaparece sozinho) | `2027-01-31` |
| `supportText` | O teu texto para os donativos (há um por defeito) | |
| `supportUrl` | Link para donativos, mostrado como QR (Ko-fi, PayPal.me, Buy Me a Coffee...) | `https://ko-fi.com/...` |
| `supportMbway` | Número MB WAY para donativos | `912 345 678` |

- **Regulamento**: botão na Arcada, com organizador, participação gratuita, período, critério (só perícia), desempate, verificação, prémio, dados e patrocínio. Muda o prémio só no início do mês: o regulamento diz que as mudanças valem a partir do mês seguinte.
- **Patrocinador**: aparece no topo da Arcada («Patrocínio: Loja X», OK abre o texto e o QR) e por baixo das instruções de cada jogo, sempre marcado como **patrocínio/publicidade**. Não há esperas, sons nem vídeos forçados, e o patrocinador não recebe dados de ninguém.
- **Donativos**: botão **♥ Apoiar o JIMMY** na Arcada e em Definições → Sobre, só se `supportUrl` ou `supportMbway` estiverem preenchidos. Diz claramente que é voluntário, de qualquer valor, e que não dá acesso a nada a mais nem conta para a Arcada.

**Cuidados em Portugal** (não é aconselhamento jurídico; confirma com um advogado ou com a SGMAI antes de dar prémios de valor):
- Concursos com prémio em que entra a **sorte** (ou sorte e perícia) são «modalidades afins» do jogo e precisam de autorização da SGMAI. Por isso todos jogam o mesmo percurso no mês e nada é sorteado: o resultado depende só da perícia. Nunca faças sorteios entre jogadores.
- A participação tem de continuar **gratuita**: nunca ligues o prémio a donativos, pagamentos ou compras do patrocinador.
- Prémios em espécie ou vales, não trocáveis por dinheiro. Prémios de valor podem ter imposto do selo: confirma antes.
- Publicidade (Código da Publicidade): o patrocínio tem de estar identificado como tal (a app já o faz). Como crianças podem jogar, não aceites patrocínios de apostas, álcool ou tabaco.
- Donativos recebidos por um particular podem ter de ser declarados nas Finanças: confirma o teu caso.

Tudo isto cabe no plano gratuito do Firebase (Spark).

### Gastos: zero no plano gratuito

No plano **Spark** (sem cartão) o Firebase nunca cobra: se o limite diário gratuito (50 000 leituras, 20 000 escritas) se esgotar, os pedidos são recusados até ao dia seguinte e a app continua a funcionar (sem sincronizar nesse dia; na Arcada aparece «O ranking está em pausa até amanhã»). Não passes para o plano Blaze e não há forma de pagar nada.

O que lê o Firebase:
- **Conta**: a sincronização lê 1 documento de 15 em 15 minutos por box com sessão iniciada (não durante um filme), mais uma vez ao arrancar e ao acabar cada filme; as mudanças feitas na box são enviadas logo.
- **Configuração** (`config/public`): 1 leitura ao arrancar e de 6 em 6 horas.
- **Arcada**: nada com o ranking desligado. Ligado, abrir a Arcada custa ~50 leituras (guardadas 10 minutos) e um recorde novo 2 escritas.

## Sons nos menus

A navegação pelos menus (setas, OK e voltar) tem sons curtos e discretos. Nunca há som durante um filme ou canal. Para os desligar: Definições › Geral › Sons nos menus.

## Contas: o mesmo JIMMY em todos os dispositivos

Ao abrir pela primeira vez, o JIMMY pergunta se queres **entrar**, **criar conta** ou **continuar como convidado**. Também dá para fazer isto mais tarde, em Definições → Conta, ou no telemóvel, em Configurar → Conta (é mais fácil escrever o e-mail lá).

- **Com conta**: as extensões, os favoritos, o «Continuar a ver» e as preferências (línguas, legendas, listas M3U, IA...) vão para a conta e aparecem em qualquer box onde entres. As mudanças sincronizam sozinhas ao fim de poucos segundos e a box vai buscar as dos outros dispositivos de 15 em 15 minutos, ao arrancar e no fim de cada filme.
- **Convidado**: tudo fica guardado só nesta box. Se depois criares uma conta, o que tinhas como convidado passa para a conta nova.
- **Terminar sessão** apaga os dados da conta desta box (continuam guardados na conta) e volta aos dados de convidado.
- O que é próprio da box não sincroniza: tamanho da interface, aceleração de vídeo, saída de áudio, PIN e porta do comando.

As contas usam o Firebase da Google, no plano gratuito (Spark), sem cartão. Para as ativar:

1. Em console.firebase.google.com, cria um projeto (o Google Analytics não é preciso).
2. **Authentication → Começar → E-mail/palavra-passe → Ativar**.
3. **Firestore Database → Criar base de dados** (modo de produção, servidor na Europa). Em **Regras**, cola o conteúdo de `config/firestore.rules` e publica.
4. **Definições do projeto → As tuas apps → Web (</>)**: regista uma app e copia `apiKey` e `projectId` para `config/cloud.json` (estes valores não são secretos; quem protege os dados são as regras).
5. Na box: `cd ~/Privatv && git pull && sudo ./deploy/install.sh` (ou põe o ficheiro em `/etc/privatv/cloud.json`, que tem prioridade).

Sem isto configurado, o JIMMY funciona como sempre, só em modo convidado.

## Amigos

Com conta, no menu **Amigos** (no telemóvel, o balão de conversa no topo do Início):

- **Convidar**: cada conta tem um código de 8 letras e o QR dele. O amigo lê o QR com a câmara do telemóvel (abre o JIMMY em Amigos) ou escreve o código em Amigos → Adicionar amigo. No Android há também **Ler QR**. A app pergunta **"Adicionar X como amigo?"** e, com **Enviar pedido**, a outra pessoa recebe um aviso **"X quer ser teu amigo. Aceitar?"** com **Aceitar**, **Recusar**, **Bloquear** ou **Mais tarde** (o pedido fica em Amigos → Amigos, com uma bolinha vermelha). Só ficam amigos quando ela aceita. **Novo código** faz o antigo (e o QR) deixar de funcionar.
- **Bloquear**: num pedido, na lista de amigos ou no topo da conversa. A pessoa deixa de ser amiga e não pode enviar pedidos, mensagens nem recomendações. Em Amigos → **Bloqueados** há **Desbloquear** (volta a poder enviar pedidos; para voltarem a ser amigos é preciso um pedido novo).
- **Conversas** a dois ou em **grupo** (até 8 pessoas, só com amigos de quem cria o grupo). Uma bolinha vermelha mostra o que há de novo.
- **Partilhar** um filme ou série (na página do título, ao lado de Favorito e Mais tarde): **Na conversa** (aparece como um cartão que abre o título) ou **Na lista** do amigo, que o vê em Amigos → Aconselhados e na fila **Aconselhado pelos amigos** do Início.
- Os nomes mostrados são os que cada um escolhe (Mudar nome); o e-mail nunca aparece aos outros.
- **Avisos**: uma mensagem ou recomendação nova de um amigo aparece num cartão no canto (no telemóvel, no topo; um toque abre a conversa), com um toque curto (no Android, o som de notificação do telemóvel). **Durante um filme não aparece nada nem toca nada**: quando o filme acaba, aparece um só cartão com o que chegou entretanto. O som desliga-se em Definições → Avisos → Som das mensagens de amigos.

O Firestore não avisa sozinho, por isso a app vai ver as novidades de 2 em 2 minutos enquanto alguém a usa (e de 5 em 5 segundos com uma conversa aberta); parada há mais de 20 minutos, não gasta leituras.

> Quem já tinha a conta configurada: volta a colar `config/firestore.rules` em Firestore → Regras e publica (há regras novas: `people`, `codes`, `requests`, `blocks`, `friendships`, `chats`, `recs`).

## Motor de torrents

O JIMMY tem um motor de streaming de torrents integrado (porta 11470, compatível com o do Stremio), desligado de origem:
descarrega só a parte que estás a ver e apaga tudo uns minutos depois de parares. Só abre o que a própria app lhe pede (cada endereço leva uma chave deste aparelho): nem uma página da internet nem outro aparelho da casa o podem pôr a descarregar outra coisa. Enquanto o vídeo está a dar, também envia a outras pessoas partes desse vídeo que já descarregou (é assim que os torrents funcionam), até 256 KB por segundo; uns segundos depois de o fechares deixa de enviar, e o que descarregou é apagado.

## Apoiar o JIMMY

Em Definições → Sobre (e na Arcada) há **♥ Apoiar o JIMMY**: um texto curto, o aviso de que o JIMMY não incentiva a pirataria (o donativo apoia o trabalho na app, nunca conteúdo) e a forma de doar. Na TV aparece um QR; no telemóvel, o botão **Abrir página de donativos**. Quem doa não recebe nada a mais: a app é igual para todos.

A forma de doar põe-se em `config/support.json` (vem com a app) ou em `/etc/privatv/support.json` (só nessa box):

```json
{ "supportUrl": "https://ko-fi.com/o-teu-nome", "supportMbway": "", "supportText": "" }
```

`supportMbway` é opcional e fica público (quem abrir o Apoiar vê o número). Sem nada preenchido, o botão aparece na mesma, com "A forma de doar vai aparecer aqui em breve".

Na página de um filme ou série não se fala de fontes: aparece só **Ver** (ou Continuar). O leitor procura a fonte quando se carrega em Ver, e só então diz alguma coisa se não houver nenhuma.

## Aviso legal

**O JIMMY não incentiva nem apoia a pirataria.** É um leitor: não aloja, não vende nem fornece filmes, séries ou canais, e não recebe dinheiro por nenhum conteúdo.

- **Extensões que vêm com a app**: Cinemeta (informação de filmes e séries), OpenSubtitles e TheSubtitleDB (legendas), WatchHub (onde ver legalmente) e YouTube (trailers). Nenhuma dá acesso a filmes ou séries. A app não traz, não sugere nem desbloqueia outras: em Extensões → Descobrir aparecem só essas, numa lista que está dentro da app. Outra extensão só se instala colando o endereço dela.
- **Canais**: a app não traz nenhuma lista. Cada pessoa põe a sua.
- **Torrents**: vêm desligados e só se ligam depois de um aviso claro.
- **Marcas**: o JIMMY não pertence nem está ligado ao Stremio, ao YouTube, ao TMDB ou a qualquer serviço de streaming. Este produto usa a API do TMDB, mas não é apoiado nem certificado pelo TMDB.

O que cada pessoa instala e vê é da sua responsabilidade: usa só fontes a que tenhas direito. O mesmo texto está na app, em Definições → Sobre → Aviso legal.

És dono de algum conteúdo e achas que há aqui alguma coisa que não devia estar? Abre um pedido em [Issues](https://github.com/privateye2012/Privatv/issues).

## Licença

O JIMMY é software livre, com a licença **GNU GPL versão 3 ou posterior** (ver [`LICENSE`](LICENSE)): podes usá-lo, copiá-lo e alterá-lo, e quem o distribuir, com ou sem alterações, tem de dar também o código, com a mesma licença. Vem sem qualquer garantia.

A versão Android leva dentro o mpv e o FFmpeg (GPL), o Qt (LGPL) e outros trabalhos livres: a lista, com as licenças e onde está o código de cada um, está em [`licenses/AVISOS.txt`](licenses/AVISOS.txt), na app em Definições → Sobre → Licenças e em `http://IP-da-box:8080/licencas`. Por causa dessa licença, na app só podem entrar peças livres.
