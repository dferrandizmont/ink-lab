# Política de privacidade do Ink Lab


Última atualização: 2027-01-01

Tradução de cortesia. Prevalece a [versão espanhola](https://inklab.mainshai.com/es/privacy/).

O Ink Lab é uma aplicação para quem desenha com marcadores de álcool: permite consultar as amostras de cor, associar a
cor de uma fotografia a um marcador da sua coleção e criar paletas com teoria da cor. É uma aplicação independente: não
foi criada, revista nem apoiada pela Ohuhu, pela DecoTime nem por qualquer outra marca.

Resumo: **não tem conta, não existe servidor próprio e os seus dados ficam no seu telemóvel.** A aplicação é totalmente
gratuita e de código aberto, e não inclui análise de utilização própria, anúncios nem rastreio. **Se não ativar a IA, a
aplicação não utiliza a rede.** Se a ativar, no Android a IA no dispositivo utiliza o ML Kit da Google, que envia à
Google dados de diagnóstico e de utilização (nunca os seus pedidos, as suas cores nem as suas fotografias); e, se
escolher o OpenRouter com a sua própria chave, é enviado exatamente o que se explica mais abaixo. Se nos escrever, a
Cloudflare reencaminha a sua mensagem para o Gmail. Guardamos uma cópia na Proton e respondemos através da Cloudflare,
sem rastrear aberturas nem cliques.

## 1. Responsável pelo tratamento


- Titular: Daniel Mont Ferrandiz
- Correio eletrónico de contacto: inklab@mainshai.com

## 2. Que dados são tratados


### Dados que ficam no seu telemóvel (não os recebemos)
A sua marca ativa, os packs e marcadores que tem, os seus próprios conjuntos e marcadores, os seus favoritos, a sua
lista de desejos, o nível de tinta dos seus marcadores (cheio, a acabar ou seco) e as suas notas de recarga, as
fotografias das suas amostras reais, as cores próprias que guarda para os seus marcadores, as suas paletas guardadas, as
suas receitas de mistura e as respetivas fotografias, o histórico das suas últimas escolhas ao associar cores, as
entradas e as fotografias do seu diário, as páginas que pinta em «Testar numa página», as suas ideias favoritas e vistas
há pouco, as suas definições, o passo das boas-vindas em que ficou, a data em que guardou pela última vez uma cópia em
ficheiro, os contadores da avaliação na loja e o registo de erros (ver abaixo) são guardados apenas no armazenamento
privado da aplicação, no seu dispositivo. De cada cor própria guarda-se apenas o código hexadecimal, nunca a fotografia
de onde a tirou. Os catálogos das 15 marcas de marcadores (Ohuhu, DecoTime, Copic, Finecolour, Touch Twin, Promarker,
Promarker Brush, Prismacolor Premier, Spectrum Noir, Arrtx, ZIG Kurecolor, Graph'it, Marvy Le Plume, Blick Studio Brush
e Artist's Loft) vêm incluídos na aplicação e tudo funciona sem ligação. «Noutras marcas», «Sombra e luz», «Misturar
com…» e o aviso de marcadores quase iguais (no detalhe de um marcador), a pesquisa por código hexadecimal, a vista
«Valores» em tons de cinzento, a pré-visualização «Visão das cores» (em «Paleta»), o «Mapa de cores» e a tradução de
receitas (em «A minha coleção» → «Ferramentas») e os «Números do diário» são calculados no seu telemóvel com esses
catálogos e os seus dados, sem enviar nada. Não há sincronização nem cópia em nenhum servidor nosso.

A cópia de segurança do sistema Android está **desativada** para esta aplicação: exclui todos os ficheiros da aplicação
da cópia na nuvem e da transferência entre dispositivos, pelo que nem as suas definições, nem a sua chave, nem os seus
dados, nem as suas fotografias, nem o registo de erros saem do telemóvel por essa via. No iPhone, as preferências, o
diário, as receitas de mistura, os seus próprios conjuntos e marcadores, as fotografias que a aplicação guarda
(incluindo as páginas que guarda no diário) e o registo de erros podem fazer parte da cópia de segurança do dispositivo
ou do iCloud que gere com a sua conta Apple: é um mecanismo da Apple, sob o seu controlo, e não um envio feito pelo
programador. O rascunho de «Testar numa página» não faz parte dela: a aplicação exclui-o dessa cópia.

### Câmara e galeria
Só quando utiliza «Comparar», «A partir de uma foto» (em «Paleta»), «A minha cor» (no detalhe de um marcador) ou «Testar
numa página», lê cores de uma fotografia em «Os meus conjuntos» ou cartões com códigos QR em «Importar um conjunto», ou
adiciona uma fotografia a uma entrada do «Diário» (em «Ideias»), à «Amostra real» de um marcador ou a uma receita de
mistura, e opta por tirar uma fotografia ou escolher uma da galeria é que a aplicação pede a permissão ou abre o seletor
do sistema. A fotografia é descodificada e analisada **no seu telemóvel**: não é carregada para lado nenhum e nunca é
enviada a um fornecedor de IA; salvo no diário, na amostra real e nas receitas (ver abaixo), também não é guardada. Em
«Comparar», da escolha conservam-se apenas a cor amostrada e o marcador associado, no seu histórico local. Em «A partir
de uma foto», extraem-se as suas cores principais para lhe propor marcadores da sua coleção; a fotografia só é mantida
em memória enquanto vê o resultado e, se guardar a paleta, guardam-se os códigos dos marcadores, nunca a fotografia. Em
«A minha cor», toca na amostra pintada na fotografia e apenas a sua cor é guardada, como código hexadecimal, nunca a
fotografia. Em «Testar numa página», a fotografia também não é guardada (ver «Testar numa página»). As fotografias de
«Os meus conjuntos» e de «Importar um conjunto» também não são guardadas (ver «Os seus próprios marcadores e
conjuntos»).

### Diário
No separador «Ideias», «Diário» permite-lhe registar as obras que pinta: título, data, sobre o que a pintou, estado,
marcadores usados, paleta associada e notas. As entradas são guardadas no seu telemóvel como os restantes dados. Cada
entrada admite até 4 fotografias, tiradas com a câmara ou escolhidas da galeria, que a aplicação copia reduzidas (no
máximo 2048 píxeis de lado) para a sua pasta privada; a fotografia original da sua galeria não é alterada. Essas
fotografias não são carregadas para lado nenhum nem enviadas às funções de IA (nem ao OpenRouter, nem ao Gemini Nano,
nem ao ML Kit), e são apagadas quando remove a fotografia ou a entrada, e com a aplicação quando a desinstala.
«Partilhar esta entrada» desenha, só quando lhe toca, uma imagem com o título, a data, o estado, a primeira
fotografia, os marcadores usados e as cores da paleta associada, e entrega-a apenas à aplicação que escolher no menu
de partilha do sistema.

### Testar numa página
«Testar numa página» (em «Amostras», em «Paleta» e em «A minha coleção» → «Ferramentas») permite-lhe
experimentar os seus marcadores numa página para colorir impressa. Tira uma fotografia da página ou escolhe uma da
galeria. A aplicação processa-a **no seu telemóvel**, sem ligação e sem IA: encontra a página, endireita-a e extrai as
linhas e as zonas que pode pintar. Se a página já estiver meio pintada, a aplicação lê na fotografia as cores das zonas
pintadas e, se quiser, preenche cada uma com o marcador mais parecido da sua coleção. Isso também acontece no seu
telemóvel.

**A fotografia da página nunca é guardada.** Fica apenas na memória do telemóvel enquanto ajusta o recorte e vê a
pré-visualização. A aplicação descarta-a quando começa a pintar, quando descarta a página ou quando sai antes de pintar. A aplicação também apaga a cópia temporária que o seletor
de fotografias do sistema deixa na sua cache. A fotografia da sua galeria não é alterada.

Para que não perca a página se o sistema fechar a aplicação, o Ink Lab guarda **um único rascunho** no seu
armazenamento privado. O rascunho contém uma imagem em tons de cinzento das linhas da página, as zonas, as cores que aplicou, as cores lidas na
fotografia e o histórico para anular, mas nunca a fotografia. Não faz parte do diário nem de nenhuma cópia de
segurança: no Android, porque a cópia do sistema está desativada, e no iPhone, porque a aplicação o exclui da cópia do
dispositivo e do iCloud. É apagado quando descarta a página, quando começa outra ou quando a guarda no diário.

Só se o pedir:

- Se guardar a página no diário, a aplicação cria ou atualiza uma entrada do diário com uma imagem da página pintada e
  com a página editável (as linhas em tons de cinzento, as zonas, as cores e o histórico; nunca a fotografia), para que
  mais tarde possa retomá-la com «Continuar a pintar». A entrada inclui também os marcadores usados; os que não tem pode
  adicioná-los à sua lista de desejos, se quiser. A imagem só tem as linhas e as cores, sem os dados ocultos de uma
  fotografia (como o local onde foi tirada). As duas ficam guardadas na pasta privada da aplicação, como as outras
  fotografias do diário, e vão na cópia em ficheiro (ver «Cópia de segurança»). São apagadas quando apaga a entrada, e a
  versão anterior é apagada quando volta a guardar a página. Em casos pouco frequentes (por exemplo, se a aplicação
  fechar nesse preciso momento), algum ficheiro pode ficar na pasta privada da aplicação até apagar os seus dados ou a
  desinstalar; não se vê na aplicação nem entra na cópia em ficheiro. No iPhone pode entrar na cópia do dispositivo ou
  do iCloud.
- Se a partilhar, a aplicação entrega uma imagem da página pintada à aplicação que escolher no menu de partilha do
  sistema. Antes, lembra-lhe que só deve partilhar desenhos que tenha o direito de divulgar. Depois, a aplicação apaga
  o ficheiro temporário que prepara para a partilha.

Esta função não pede novas permissões: usa a câmara e a galeria, tal como o diário.

### Amostras reais, nível de tinta e receitas de mistura
No detalhe de um marcador que tem, pode indicar o nível de tinta (cheio, a acabar ou seco), escrever uma nota de
recarga com até 80 caracteres e adicionar uma fotografia da sua amostra real em papel, que a aplicação copia reduzida
(cerca de 1024 píxeis de lado) para a sua pasta privada. Em «A minha coleção» → «Ferramentas» pode guardar as suas
próprias receitas de mistura (nome, marcadores, notas e uma fotografia opcional, reduzida a 2048 píxeis de lado no
máximo). Tudo isto fica no seu telemóvel: as fotografias não são carregadas para lado nenhum nem enviadas às funções de
IA, são apagadas quando as remove ou apaga a receita, e com a aplicação quando a desinstala. Só saem do telemóvel se
guardar uma cópia em ficheiro (ver abaixo) e a enviar para algum lado.

### Partilhar como texto
«Partilhar como texto» (em «Paleta»), a exportação da sua coleção em CSV ou texto e a receita traduzida (em
«Ferramentas») preparam um texto com os marcadores (a marca, os códigos e, consoante o caso, os nomes, as cores e se
estão secos) e, só quando lhe toca, entregam-no à aplicação que escolher no menu de partilha do sistema ou copiam-no
para a área de transferência. «Importar de texto» e a importação de códigos leem apenas o texto que cola ou escreve;
não abrem ligações nem se ligam a nada.

### Os seus próprios marcadores e conjuntos
Em «Os meus conjuntos» pode criar conjuntos com marcadores que não estão nos catálogos: o nome do conjunto, os códigos,
os nomes e as cores. Ficam na pasta privada da aplicação e vão nas suas duas cópias de segurança.

«Obter as cores» retira as cores de uma fotografia: da carta que imprime («Ler carta»), da carta do fabricante ou das
suas amostras («A partir de uma foto»), ou de uma só amostra («Um a um»). A fotografia é processada no seu telemóvel e
não é guardada. Para poder ler as cartas que imprime, a aplicação recorda no seu telemóvel as últimas (até 10): que
marcadores havia em cada página. Esse registo não vai em nenhuma das duas cópias de segurança da aplicação; no iPhone
pode fazer parte da cópia do dispositivo ou do iCloud, como as restantes definições.

Um conjunto só sai do telemóvel se o partilhar. Como texto, como ficheiro JSON ou como cartões com códigos QR, leva o
nome do conjunto e os códigos, nomes e cores dos seus marcadores. Como carta para imprimir («Imprimir carta»), são
imagens com o nome do conjunto e os códigos e nomes dos seus marcadores. É entregue apenas à aplicação que escolher no
menu de partilha do sistema ou, se tocar em «Copiar» no texto, à área de transferência; quem o receber pode lê-lo.

«Importar um conjunto» lê no seu telemóvel o texto, o ficheiro ou os cartões com códigos QR que escolher ou fotografar:
não abre ligações nem se liga a nada, e as imagens não são guardadas. Os marcadores e as cores que cria nunca são
enviados para a IA da OpenRouter.

### Avaliação na loja
De vez em quando, depois de guardar uma paleta ou uma nova entrada do diário, o Ink Lab pode pedir à loja (Google Play
no Android, a App Store no iPhone e no iPad) que lhe mostre a janela para avaliar a aplicação. Não o pede na primeira
semana, nem durante um restauro ou logo depois de restaurar ou importar uma cópia de segurança, nem mais de três vezes
no total (no máximo uma por versão e com pelo menos 90 dias de intervalo), e **é a loja que decide** se a janela
aparece. Para pedir essa janela, a aplicação usa a biblioteca de avaliações do Google Play no Android (uma comunicação
interna do telemóvel com a aplicação Google Play) e a função do sistema no iPhone e no iPad. **O Ink Lab apenas indica à
loja de que aplicação se trata:** não lhe passa as suas paletas, a sua coleção nem nenhum outro dado seu, e não sabe se
avaliou nem o que escreveu. A sua classificação e a sua crítica são escritas na janela da loja e **recebe-as a Google ou
a Apple, com a sua conta da loja** e segundo as suas próprias condições. Também pode abrir a página do Ink Lab na loja
quando quiser com «Avaliar o Ink Lab» (Definições → Acerca de).

Para decidir quando perguntar, a aplicação guarda no seu telemóvel alguns contadores: o dia em que a abriu pela primeira
vez, o último dia em que a abriu, em quantos dias diferentes a abriu, quantas vezes pediu a avaliação, o dia e a versão
do último pedido, e quantas vezes a loja não conseguiu mostrar a janela (à terceira deixa de tentar). São apenas datas e
contagens: não guardam o que faz dentro da aplicação nem nada do que escreve. Esses contadores não fazem parte da cópia
de segurança da aplicação (nem do texto nem do ficheiro) e o Ink Lab não os envia a ninguém. No Android também não saem
do telemóvel, porque a cópia de segurança do sistema está desativada para esta aplicação; no iPhone e no iPad podem
fazer parte da cópia do dispositivo ou do iCloud, se a tiver ativada, tal como as restantes definições da aplicação.

### Modo cavalete e atalhos
O modo cavalete (em «Paleta») mostra a paleta em grande e mantém o ecrã ligado enquanto está aberto; ao fechá-lo, o
ecrã volta a apagar-se normalmente. Não pede permissões nem guarda ou envia dados. Os atalhos do ecrã principal (toque
longo no ícone no Android, ações rápidas no iPhone) só abrem «Comparar uma cor», «Nova paleta» ou «Pesquisar amostras»:
não levam dados seus.

### Cópia de segurança
«Exportar» (Definições → Cópia de segurança) gera um texto JSON, não um ficheiro, com as suas definições, as definições
não secretas da IA, a sua coleção, favoritos, lista de desejos, marcadores secos, níveis de tinta e notas de recarga,
cores próprias, os seus próprios conjuntos e marcadores, paletas, histórico, ideias favoritas e vistas há pouco, as
entradas do diário e as suas receitas de mistura (com os nomes internos dos ficheiros das respetivas fotografias e das
fotografias das suas amostras, não as fotografias nem as páginas editáveis), e **copia-o para a área de transferência**
para que o cole onde quiser; «Importar» recebe-o quando o cola. Ao importar, a cópia substitui os seus dados atuais,
incluindo o diário: as entradas que não constem dela são apagadas juntamente com as suas fotografias, e a aplicação
avisa-o antes. A cópia não está cifrada, não contém nenhum identificador e nunca inclui a sua chave de API nem nenhuma
fotografia. O que fizer com ele depois (guardá-lo na sua nuvem, enviá-lo numa mensagem...) fica fora da aplicação. Tenha
em conta que, consoante o sistema, a área de transferência pode ser visível para o seu teclado ou para outras
aplicações.

«Partilhar cópia de segurança» (Definições → Os teus dados → Cópia em ficheiro) cria um ficheiro ZIP com essa mesma
cópia e, além disso, as fotografias do seu diário (incluindo as páginas pintadas), das suas amostras reais e das suas
receitas de mistura, e as páginas editáveis guardadas a partir de «Testar numa página». Escreve-o na pasta
temporária (cache) da aplicação e abre o menu de
partilha do sistema para que o guarde em Ficheiros, Drive ou na aplicação que escolher: só vai para onde o enviar, e a
aplicação apaga os ficheiros de cópia anteriores dessa pasta ao criar o seguinte. «Restaurar de um ficheiro» abre o
seletor de documentos do sistema, que não precisa de nenhuma permissão (o seletor deixa uma cópia do ficheiro
escolhido na cache da aplicação, e a aplicação apaga-a ao terminar); o ficheiro é verificado por inteiro antes de se
escrever o que quer que seja e a aplicação pede-lhe confirmação, porque substitui os seus dados atuais, fotografias
incluídas, e apaga as fotografias que não estejam no ficheiro. Nenhuma cópia, nem a da área de transferência
nem o ficheiro, inclui a sua chave de API nem o rascunho de «Testar numa página».

A aplicação memoriza ainda, apenas no seu telemóvel, a data em que guardou pela última vez uma cópia em ficheiro, para
lha mostrar e lhe sugerir uma nova cópia quando tiverem passado mais de 30 dias. Essa data não faz parte de nenhuma
cópia.

### Registo de erros
Se a aplicação sofrer um erro inesperado, escreve uma breve entrada num ficheiro do seu armazenamento privado, no seu
telemóvel, para que a falha possa ser localizada e corrigida. Cada entrada contém a hora, a versão da aplicação, a
plataforma e a versão do sistema, a parte da aplicação em que o erro foi capturado, a primeira linha da mensagem de erro
(no máximo 300 caracteres) e um rasto técnico abreviado do código (stack trace). Antes de guardar uma entrada, a
aplicação substitui os parâmetros dos endereços web, os tokens e as chaves, os endereços de correio eletrónico e os
nomes de pastas que identificam a aplicação ou o utilizador do dispositivo. O registo destina-se a dados técnicos, não
aos seus conteúdos, embora uma mensagem de erro possa, ocasionalmente, incluir um fragmento do que a aplicação estava a
tratar nesse momento. O ficheiro tem um limite de cerca de 200 KB e conserva-se um único ficheiro anterior; as entradas
mais antigas são descartadas. O registo **nunca sai do telemóvel por si só**: nada é carregado e a aplicação não utiliza
nenhum serviço de relatórios de falhas. Em Definições → Acerca de, «Partilhar registo de erros» entrega o ficheiro, só
quando lhe toca, à aplicação que escolher no menu de partilha do sistema, e só vai para onde o enviar; «Limpar registo
de erros» apaga-o, juntamente com o ficheiro anterior. No Android, fica excluído da cópia na nuvem e da transferência
entre dispositivos, como os restantes dados da aplicação; no iPhone, pode fazer parte da cópia de segurança do
dispositivo ou do iCloud, também como os restantes dados da aplicação.

### IA opcional
Está **desligada por predefinição** (Definições → Assistente de IA → Sugerir com IA). Com ela desligada, a aplicação não abre
nenhuma ligação de rede e não chama o ML Kit. Se a ativar, a aplicação mostra-lhe antes o que sairia do telemóvel e pode
escolher entre:

- **Teoria da cor (motor local):** sem IA e sem rede.
- **No dispositivo (Gemini Nano, em Android compatível, através do ML Kit da Google):** o seu cenário e os códigos de
  cor são processados no seu telefone e não são enviados para lado nenhum. Ao ativar a IA, a aplicação utiliza o ML Kit
  para verificar se o Gemini Nano está disponível e, se escolher esta opção, para o descarregar e gerar as sugestões.
  Quando é utilizado, **o ML Kit envia à Google**, por HTTPS e em lotes (aproximadamente uma vez por dia), dados de
  diagnóstico e de utilização: informações do dispositivo (fabricante, modelo, versão e compilação do sistema), da
  aplicação (nome do pacote e versão), identificadores do dispositivo e outros, incluindo identificadores por
  instalação, métricas de desempenho, a configuração da API, o tamanho da entrada e da saída, a versão da
  funcionalidade, o tipo de evento, códigos de erro e os idiomas configurados. A Google indica que os utiliza para
  diagnóstico e análise de utilização e que não os transfere a terceiros
  (https://developers.google.com/ml-kit/android-data-disclosure). Esse envio não inclui o conteúdo dos seus pedidos, as
  suas cores nem as suas fotografias, apenas o respetivo tamanho. O programador não recebe esses dados: são tratados
  pela Google segundo as suas próprias condições e a sua política de privacidade (https://policies.google.com/privacy).
  Se o modelo não estiver no telemóvel, o Android descarrega-o uma vez através dos serviços da Google; essa
  transferência e o modelo regem-se pelas condições da Google. No iPhone não se usa o ML Kit: a IA no dispositivo é
  o Apple Intelligence (ver o ponto seguinte).
- **No iPhone (Apple Intelligence, no iOS 26 ou posterior e num iPhone compatível):** o seu cenário e os códigos de cor
  são processados no seu telemóvel pelo modelo da Apple que vem com o Apple Intelligence, através da framework
  Foundation Models da Apple. A aplicação não transfere o modelo (o iOS instala-o e gere-o), não usa nenhum outro serviço
  para esta opção e não envia nada: nem os seus pedidos, nem as suas cores, nem as suas fotos.
- **OpenRouter com a sua chave:** só se escolher o OpenRouter, guardar a sua chave e tocar em «Sugerir com IA» em
  «Paleta», a aplicação envia, **a partir do seu telemóvel diretamente para `openrouter.ai`, por HTTPS e com a sua
  própria chave e a sua própria conta**: a marca (identificador e nome), o modo de paleta, o nome da cena (em inglês), o
  código e o nome do marcador base (se existir) e se está fixado, o tamanho da paleta, os códigos e as cores
  hexadecimais do catálogo dos marcadores candidatos da sua coleção (não os seus nomes), as definições de geração
  (modelo, temperatura e limite de comprimento), instruções fixas da aplicação e o cabeçalho `X-Title: Ink Lab`. Para
  lhe mostrar os modelos disponíveis, a aplicação consulta o catálogo do OpenRouter (com a sua chave, se a tiver
  guardado). **Nunca** são enviadas fotografias (o pedido indica que não leva imagem e a aplicação não tem forma de a
  anexar), as suas cores próprias, os seus favoritos, as suas paletas guardadas nem identificadores seus. Como em
  qualquer ligação à Internet, o OpenRouter e o fornecedor do modelo veem o endereço IP do seu dispositivo. Recebem esse
  pedido e aplicam as **suas próprias** condições e políticas de privacidade, incluindo quanto ao tempo durante o qual o
  conservam, que pode ler em https://openrouter.ai/privacy. O programador não o vê, o pedido não passa por nenhum
  servidor seu e a aplicação não o guarda.

A sua chave do OpenRouter é guardada no armazenamento seguro do sistema (Android Keystore ou Porta-chaves do iOS, apenas
neste dispositivo). Não é enviada ao programador, não é incluída nas cópias de segurança e pode apagá-la em «Definições»
quando quiser. Se a IA falhar, a aplicação volta à teoria da cor.

### Permissões
A aplicação pede a permissão de **câmara ou fotografias** apenas quando utiliza «Comparar», «A partir de uma foto» ou «A
minha cor», ou adiciona uma fotografia ao «Diário», a uma amostra real ou a uma receita de mistura, ou tira ou escolhe a
fotografia de uma página em «Testar numa página», de uma carta ou de uma amostra para ler as suas cores em «Os meus
conjuntos», ou de cartões com códigos QR em «Importar um conjunto». No Android declara o acesso à **Internet** e ao
**estado da rede** (`INTERNET` e `ACCESS_NETWORK_STATE`), que só são utilizados com a IA ativada: para a IA opcional com
o OpenRouter e para os diagnósticos que o ML Kit envia à Google quando se utiliza a IA no dispositivo. Não pede
localização, contactos, calendário, microfone nem notificações, e não utiliza o identificador de publicidade. Se
partilhar uma paleta, um conjunto, uma carta de amostras, uma entrada do diário ou uma página pintada como imagem, um
ficheiro de cópia ou o registo de erros, só é entregue à aplicação que escolher no menu de partilha do sistema; a
aplicação não precisa de nenhuma permissão para isso, nem para escolher um ficheiro de cópia com o seletor do sistema. O
modo cavalete, os atalhos e a avaliação na loja não precisam de permissões. No iPhone, o manifesto de privacidade da
aplicação declara, como a Apple exige, que uma biblioteca usada pela aplicação (para ler a sua própria versão) pode
consultar a data dos ficheiros; só o faz com os ficheiros da própria aplicação, no seu espaço privado (motivo C617.1), e
essa informação não sai do telemóvel.

### Dados que NÃO são tratados
- A aplicação não pede nem guarda nome, correio eletrónico, telefone, idade nem qualquer dado de conta: não há contas.
  Só ficamos a conhecer o seu endereço de correio eletrónico se nos escrever (ver «Se nos escrever»).
- O programador não utiliza análise de utilização nem relatórios de erros, e não há anúncios, publicidade personalizada
  nem rastreio entre aplicações. A única exceção na aplicação são os dados de diagnóstico e de utilização que o ML Kit
  envia à Google quando utiliza a IA no dispositivo (ver «IA opcional»); o programador não os recebe. Fora da aplicação,
  as nossas respostas por correio eletrónico não incluem qualquer rastreio de aberturas nem de cliques (ver «Se nos
  escrever»).
- O registo de erros (ver «Registo de erros») não é um relatório de falhas automático: nada é enviado por si só, e só
  sai do telemóvel se o partilhar.
- Não recebemos as suas fotografias, as suas coleções, as suas paletas nem a sua chave.

### Se nos escrever
Pode escrever-nos para inklab@mainshai.com. Utilizamos o seu endereço de correio eletrónico, o seu nome, se o indicar, e
o que nos contar para lhe responder e resolver o que nos perguntar. Se exercer um direito em matéria de proteção de
dados, tratamos o seu pedido para cumprir as obrigações que o RGPD nos impõe (artigo 6.º, n.º 1, alínea c)). Se
precisarmos de conservar uma conversa por causa de uma reclamação, fazemo-lo com base no nosso interesse legítimo em
declarar, exercer ou defender um direito num processo judicial (artigo 6.º, n.º 1, alínea f)), durante o tempo
necessário para esse fim. Não nos envie a sua chave de API nem cópias
de segurança com dados que não queira partilhar: para um erro bastam-nos dados de teste.

Pelo caminho intervêm estes fornecedores, também nas mensagens enviadas para dev@mainshai.com, o endereço que as versões
até à 0.6.2 utilizavam:

- **Cloudflare** (Cloudflare, Inc., Estados Unidos) recebe a sua mensagem no nosso domínio, reencaminha-a de imediato
  para a nossa caixa de correio e envia também as nossas respostas. Não guarda as mensagens depois de entregues, mas
  guarda um registo técnico de cada reencaminhamento e de cada resposta (remetente, destinatário, assunto, data,
  verificações de autenticação e resultado da entrega). Nós podemos consultar esse registo durante 30 dias; a Cloudflare
  não publica durante quanto tempo o conserva nem se pode ser apagado antes. Se nos pedir a eliminação, transmitiremos
  também o pedido à Cloudflare e comunicar-lhe-emos o resultado. A Cloudflare trata também o correio nos Estados Unidos.
- **Google** (Gmail; Google Ireland Limited) é a caixa de correio onde lemos a sua mensagem, guardamos as nossas
  respostas e conservamos a conversa. A Google também pode tratar estes dados nos Estados Unidos.
- **Proton** (Proton AG, Suíça) guarda uma cópia das mensagens que recebemos, como salvaguarda. Não respondemos a partir
  daí.

Não acrescentamos às nossas respostas imagens invisíveis nem ligações que registem se as abre ou se clica nelas e,
segundo a sua documentação, a Cloudflare também não.

**Durante quanto tempo os guardamos.** Guardamos a conversa no Gmail (e no programa de correio do nosso computador, que
se sincroniza com o Gmail) e a cópia na Proton, no máximo, durante um ano a contar da última mensagem da conversa, salvo
se precisarmos de as conservar durante mais tempo para tratar uma reclamação. Fazemos uma limpeza de três em três meses
e, em cada uma, apagamos o que completaria o ano antes da seguinte. Se deixarmos de utilizar algum desses serviços,
apagamos o que lá estiver. Se nos pedir que apaguemos as suas mensagens mais cedo e se aplicar o direito ao apagamento,
apagamo-las de todos eles. Se tivermos de conservar alguns dados, explicamos-lhe quais e porquê.

Até 20 de novembro de 2026, esta política dizia que enviávamos as respostas através da Brevo (Sendinblue SAS, França) e,
de 20 de novembro a 4 de dezembro de 2026, através da Resend (Plus Five Five, Inc., Estados Unidos). Através de nenhuma
delas foi enviada qualquer resposta a quem nos tivesse escrito, apenas testes do titular. Já não utilizamos nenhuma
delas para o correio de suporte, apagámos o que a Brevo guardava e encerrámos a respetiva conta.

Se reportar uma sugestão da IA («Reportar esta sugestão», em «Paleta»), a aplicação abre a sua aplicação de correio
eletrónico com uma mensagem já escrita para inklab@mainshai.com: o motivo que escolher, a versão da aplicação, o
fornecedor e o modelo de IA, a marca, o modo ou a cena, o código do marcador base e os códigos, papéis e justificações
dessa sugestão. Nunca inclui a sua chave de API nem fotografias. Só nos chega se o enviar, e utilizamo-lo para rever o
conteúdo reportado e melhorar as sugestões. Se não houver aplicação de correio eletrónico, o relatório é copiado para a
área de transferência para que o cole.

«Enviar comentários» (Definições → Acerca de) abre a sua aplicação de correio eletrónico com uma mensagem para
inklab@mainshai.com que já indica a versão da aplicação, a plataforma e a versão do sistema, e deixa espaço para
escrever. Nada é enviado a menos que envie a mensagem, e o registo de erros não é anexado. Se não houver aplicação de
correio eletrónico, o endereço é copiado para a área de transferência. Se nos enviar o registo de erros, utilizamo-lo
apenas para localizar e corrigir a falha.

## 3. Finalidades e fundamento jurídico


| Tratamento | Finalidade | Fundamento jurídico (RGPD) |
|---|---|---|
| Coleções, os seus próprios conjuntos e marcadores, nível de tinta e notas, lista de desejos, cores próprias, favoritos, paletas, receitas de mistura, diário, páginas de «Testar numa página» e definições no seu telemóvel | Permitir-lhe utilizar a aplicação e conservar o seu trabalho | Não os recebemos: ficam no seu dispositivo, sob o seu controlo |
| Fotografia de «Comparar», de «A partir de uma foto», de «A minha cor», de «Testar numa página», de «Obter as cores», de «Importar um conjunto», do «Diário», de uma amostra real ou de uma receita de mistura | Encontrar os marcadores mais parecidos, ler a cor das suas amostras ou de uma carta, ler os códigos QR de um conjunto, extrair as linhas, as zonas e as cores de uma página para colorir ou guardar a fotografia de uma obra, de uma amostra ou de uma receita | É processada (e, no diário, na amostra real e nas receitas, guardada) apenas no seu telemóvel, a seu pedido; as fotografias de «Testar numa página», de «Obter as cores» e de «Importar um conjunto» não são guardadas; não as recebemos |
| Registo de erros no seu telemóvel | Localizar e corrigir as falhas da aplicação | É guardado apenas no seu telemóvel e não o recebemos. Se optar por no-lo enviar: o seu pedido e o nosso interesse legítimo em corrigir a falha (artigo 6.º, n.º 1, alínea f)) |
| Diagnósticos do ML Kit (apenas com a IA no dispositivo, no Android) | Diagnóstico e análise de utilização do SDK, segundo a Google | São enviados apenas se decidir ativar a IA opcional; são tratados pela Google enquanto fornecedora do ML Kit, segundo as suas próprias condições e a sua política de privacidade; não os recebemos |
| IA com o OpenRouter (opcional) | Gerar sugestões de paleta | O seu consentimento ao ativá-la e utilizar a sua própria chave; o tratamento é feito pelo OpenRouter segundo as suas condições |
| Mensagens de suporte, comentários e relatórios de sugestões da IA | Responder à sua consulta e rever o conteúdo reportado | O seu pedido e o nosso interesse legítimo em atendê-lo (artigo 6.º, n.º 1, alínea f)) |
| Pedidos de exercício de direitos em matéria de proteção de dados | Atender e documentar o seu pedido | Cumprir as obrigações que o RGPD nos impõe (artigo 6.º, n.º 1, alínea c)) |
| Conservação de uma conversa por causa de uma reclamação | Declarar, exercer ou defender um direito num processo judicial | O nosso interesse legítimo (artigo 6.º, n.º 1, alínea f)), durante o tempo necessário |

Não tomamos decisões automatizadas nem definimos perfis sobre si.

## 4. Quem recebe os dados
A aplicação não transmite dados ao programador. Se ativar a IA, no Android a **Google** recebe os dados de diagnóstico e
de utilização que o ML Kit envia quando se utiliza a IA no dispositivo. Se utilizar a IA com o OpenRouter, o pedido
descrito acima é recebido pelo **OpenRouter** e pelo **fornecedor do modelo** que escolher, em seu nome e com a sua
chave. Se nos enviar uma mensagem de suporte, comentários, um relatório de uma sugestão ou o registo de erros, recebe-os
o titular em inklab@mainshai.com (ou em dev@mainshai.com, o endereço que a aplicação utilizava até à versão 0.6.2) a
partir do serviço de correio eletrónico que escolher. Pelo caminho intervêm os fornecedores explicados em «Se nos
escrever», cada um no passo que a tabela indica:

| Fornecedor | Para quê | Onde |
|---|---|---|
| Cloudflare, Inc. | Receber e reencaminhar o correio de suporte, enviar as respostas; registo técnico dos reencaminhamentos e envios | EUA |
| Google Ireland Limited (Gmail) | Caixa de correio do correio de suporte | Irlanda; a Google LLC pode tratar dados nos EUA |
| Proton AG | Cópia de salvaguarda do correio recebido | Suíça |

Se partilhar o registo de erros com outra pessoa ou serviço, só esse destinatário o recebe. Se avaliar a aplicação na
loja, quem recebe diretamente a sua classificação e a sua crítica é a **Google** ou a **Apple**, com a sua conta da
loja; não passam pela aplicação. O programador só vê depois o que a loja publica ou lhe mostra na sua consola (a
classificação, a crítica e o seu nome público; no Google Play, também dados técnicos como o modelo do dispositivo e as
versões do sistema e da aplicação) e pode responder-lhe aí.

## 5. Transferências internacionais
Para o correio de suporte, a Cloudflare e a Google podem tratar dados nos Estados Unidos. A Cloudflare, Inc. e a Google
LLC aderiram ao Quadro de Privacidade de Dados UE-EUA, o Data Privacy Framework (decisão de adequação da Comissão
Europeia de 10 de julho de 2023); o acordo de tratamento de dados da Cloudflare inclui ainda cláusulas contratuais-tipo.
A Proton está na Suíça, país com decisão de adequação da Comissão Europeia. Fora do correio de suporte, o programador não realiza transferências
de dados. Se utilizar a IA com o OpenRouter, o pedido vai para o fornecedor que escolher, que pode tratá-lo noutras
regiões e segundo as suas próprias condições. A Google pode tratar os diagnósticos do ML Kit noutros países, segundo as
suas próprias condições. A loja em que avaliar a aplicação (Google Play ou a App Store) pode tratar a sua classificação
e a sua crítica noutros países, segundo as suas próprias condições. Os restantes serviços que decida utilizar (correio
eletrónico, nuvem, destino de um texto copiado ou de um ficheiro ou imagem partilhados) regem-se pelas suas próprias
condições.

## 6. Durante quanto tempo são conservados


- **Dados no seu telemóvel:** até desinstalar a aplicação ou apagar os seus dados nas definições do sistema (e, se for o
  caso, dos textos ou ficheiros de cópia de segurança que tiver guardado). As fotografias do diário (incluindo as páginas
  pintadas e editáveis de «Testar numa página»), das amostras e das receitas são ainda apagadas quando remove a
  fotografia, a entrada ou a receita (no caso das páginas guardadas, com a ressalva explicada em «Testar numa
  página»).
- **Rascunho de «Testar numa página»:** no seu telemóvel, até descartar a página, começar outra ou guardá-la no
  diário, ou até apagar os dados da aplicação ou a desinstalar. A fotografia da página nunca é conservada.
- **Registo de erros:** no seu telemóvel, até o limpar com «Limpar registo de erros», apagar os dados da aplicação ou
  desinstalá-la. Como nunca ultrapassa cerca de 200 KB mais um ficheiro anterior, as entradas mais antigas vão sendo
  descartadas.
- **Mensagens de suporte, comentários e registos de erros que nos enviar:** tal como se explica em «Se nos escrever»: no
  máximo, um ano a contar da última mensagem da conversa no Gmail (e no programa de correio do nosso computador, que se
  sincroniza com o Gmail) e na cópia da Proton, com uma limpeza de três em três meses, salvo se precisarmos de os
  conservar durante mais tempo para tratar uma reclamação. A Cloudflare não guarda as mensagens depois de entregues;
  podemos consultar o seu registo técnico dos reencaminhamentos e das respostas durante 30 dias, e a Cloudflare não
  publica durante quanto tempo o conserva.

## 7. Os seus direitos


Pode exercer os seus direitos de **acesso, retificação, apagamento, oposição, limitação do tratamento e portabilidade**
escrevendo para inklab@mainshai.com. Responder-lhe-emos no prazo de um mês.

Não recebemos os dados guardados no seu telemóvel, pelo que não os podemos ver nem apagar por si. Pode apagá-los
desinstalando a aplicação ou apagando os seus dados nas definições do sistema, e levá-los consigo com «Exportar»
(Definições → Cópia de segurança; as fotografias não fazem parte desse texto) ou com «Guardar cópia num
ficheiro» (que as inclui). Relativamente ao que tiver enviado ao OpenRouter, exerça os seus direitos junto do
OpenRouter e do fornecedor do modelo; quanto aos diagnósticos
do ML Kit, junto da Google.

Se considerar que não tratámos devidamente os seus dados, pode apresentar reclamação à autoridade espanhola de proteção
de dados (Agencia Española de Protección de Datos): https://www.aepd.es

## 8. Menores


A aplicação não se destina a menores de 13 anos (ou da idade mínima equivalente no seu país). Não pede a idade nem
recolhe dados pessoais de ninguém, incluindo de menores: não há contas e os seus dados ficam no dispositivo. A IA com o
OpenRouter exige uma conta própria num terceiro, que os menores não devem criar sem autorização dos pais ou tutores.

## 9. Segurança
Não há servidor do programador nem transmissão de dados a partir da aplicação, exceto com a IA opcional ativada (a
janela de avaliação é mostrada pela loja, não pela aplicação; ver «Avaliação na loja»). Os seus dados estão no espaço
privado da aplicação; a sua chave, no Keystore ou no Porta-chaves; as ligações ao OpenRouter utilizam HTTPS e não seguem
redirecionamentos. Proteger o seu telemóvel (bloqueio de ecrã, cifragem, sem root nem jailbreak) é da sua
responsabilidade. O código é público e qualquer pessoa pode verificar o que faz.

## 10. Alterações a esta política


Se mudar o que a aplicação faz com os dados, atualizaremos esta página e a data acima. Se a alteração for importante
(por exemplo, se alguma funcionalidade enviasse dados para fora do telemóvel), também o indicaremos na aplicação e só
seria ativada com o seu consentimento.

## 11. Contacto


inklab@mainshai.com
