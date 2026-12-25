# Mais Dados | WTS Suite 13.0: resumo

Suíte única para servidores WTS/RDS (Windows Server 2012, 2012 R2, 2016, 2019 e 2022, com PowerShell 3.0 ou mais novo, em KVM/OCI/QCOW2), com ou sem TSplus. Ela junta o V10, os otimizadores V3, V4, V6 e V7, o HEAP-WIN32K, o REPARAR WMI e os demais scripts em um único menu.

**Regra central:** nada roda que interrompa usuários conectados. O script nunca reinicia o servidor, o TermService ou a rede. O Spooler só é reiniciado com aviso e confirmação digitada. Toda otimização tem simulação, backup em JSON e rollback.

## Como usar

1. Copie para a mesma pasta: `WTS_Suite_GUI.ps1`, `WTS_Suite.ps1`, `WTS_Sessoes.ps1`, `ABRIR_WTS_SUITE.bat`, `ABRIR_WTS_SUITE_CONSOLE.bat` e `ABRIR_GERENCIADOR_SESSOES.bat`. O DiskSpd é opcional e fica em `DiskSpd\amd64\diskspd.exe`.
   Instaladores opcionais também ficam nessa pasta (veja "Instaladores na pasta"). Eles não estão no repositório.
2. Dê dois cliques em `ABRIR_WTS_SUITE.bat`. Abre a **interface gráfica** e pede elevação sozinha. Nada precisa ser instalado: é WPF, que já vem no Windows.
3. **Na primeira vez em cada servidor, rode Otimização > Simular** e leia o relatório (botão "Abrir relatório" no rodapé) antes de aplicar.
4. As saídas ficam em `C:\Logs`: log, relatório HTML, backups em `C:\Logs\WTS_Backup`, medições em `C:\Logs\WTS_Snapshots` e ações feitas na tela de sessões em `C:\Logs\WTS_GUI_acoes.log`.

O menu em texto continua igual: `ABRIR_WTS_SUITE_CONSOLE.bat`. As flags ficam no topo do `WTS_Suite.ps1`, no estilo do V10.

## Interface gráfica

Menu lateral azul, conteúdo claro (ou escuro, no botão da lua), console de atividades no rodapé e barra de progresso. Tarefas longas (DISM, SFC, diagnóstico) rodam em segundo plano: a janela não trava, e só uma tarefa roda por vez.

| Página | O que tem |
|---|---|
| Painel | Nota de saúde, críticos, alertas e sessões; gráfico de uso (ao vivo, 24 h, 7 ou 30 dias); sugestões da última análise por gravidade; saúde da máquina, situação (reinício, alertas, agendamento), últimas atividades e sessões por memória. Atualiza a cada 15 s |
| Sessões e processos | Consumo por usuário (CPU, RAM, memória privada, handles, rdpclip), top 60 processos com alerta de vazamento, rdpclip por usuário. Atualiza a cada 5 s. Enviar mensagem, desconectar, logoff e encerrar processo. Botão **Gerenciador de sessões...** abre a janela de ações em lote (veja abaixo) |
| Otimização | Perfis Leve, Padrão e Máximo, com valores calculados pela RAM e pelo número de usuários. Cada ajuste pode ser desmarcado. Simular e Aplicar |
| Heap / TSplus | Valores recomendados calculados, Simular e Aplicar |
| Reparos do Windows | Saúde rápida, DISM, SFC, CHKDSK leitura, WinSxS, WMI, Windows Update, fila de impressão, StorSvc, Spooler, CHKDSK no boot |
| Domínio e DNS | Diagnóstico, canal seguro, senha da conta de computador, hora, cache DNS, troca de DNS por placa |
| Diagnósticos | Diagnóstico completo, logon lento, telas azuis, "é seguro reiniciar?", RDP/clipboard |
| Perfis de usuário | Lista e exclui perfis antigos ou temporários |
| Saúde e histórico | Nota de saúde de 0 a 100, relatório para o cliente e gráficos de tendência (24 h, 7, 30 ou 90 dias) |
| Antivírus | Antivírus detectado e exclusões sugeridas. Aplica no Defender só o que você selecionar |
| Ferramentas | Agendamento, pacote para suporte, rollback com lista de backups, botão para o modo console |
| Configurações | Empresa e logo, limites e canais de alerta, origem da atualização, limites do Oracle |

### Confirmações

| Ação | Confirmação |
|---|---|
| Enviar mensagem, desconectar sessão (não fecha programas) | Sim/Não |
| Logoff de usuário (um ou vários, ou desconectadas há mais de N min) | Digitar LOGOFF |
| Reset de sessão (rwinsta), no Gerenciador de sessões | Digitar RESET |
| Encerrar processo | Digitar ENCERRAR. Processos do sistema e da sessão (csrss, winlogon, explorer, dwm etc.) ficam bloqueados |
| Excluir perfis | Digitar EXCLUIR |
| Reiniciar o Spooler | Digitar REINICIAR |
| Agendar CHKDSK no boot | Digitar AGENDAR |
| Aplicar otimização, heap, DNS, RDP, rollback, reparos pesados | Sim/Não com o impacto descrito |
| Exclusões no Defender, atualização da suíte, tarefa de alertas | Sim/Não com a lista do que será feito |
| Reset do repositório WMI e reinício do serviço WMI | Não ficam na interface. Só no modo console, com confirmação digitada |

## Layout novo (13.0)

A interface segue o visual do Mais Detect: menu azul em degradê, página atual fundida ao conteúdo e blocos claros. Os reparos, as otimizações e as confirmações continuam os mesmos.

- **Tema claro ou escuro:** botão no topo. A escolha fica salva por usuário (`%LOCALAPPDATA%\WTS_Suite\tema.txt`) e vale também para o Gerenciador de sessões. A janela reabre para trocar.
- **Menu recolhível**, com contadores de sugestões em aberto e de sessões.
- **Gráfico no Painel:** memória, CPU, memória virtual, disco livre, latência, sessões ou nota. Passe o mouse para ver o valor. Os períodos usam o histórico em CSV que a suíte já grava; "Ao vivo" usa as leituras da própria janela.
- **Sino de avisos:** reinício pendente, disco ou memória no limite, sessões desconectadas, servidor ligado há muito tempo e versão nova.
- **Console no rodapé:** fica recolhido e abre sozinho quando uma tarefa começa.
- **Tela pequena:** a coluna da direita desce para baixo do conteúdo.
- **Ícones em vetor** (Lucide, licença ISC): não dependem de fonte instalada, aparecem iguais do Server 2012 em diante.
- **Correções em gráficos:** a página Saúde e histórico podia falhar ao montar os gráficos, e as linhas (também nas do relatório) podiam ser desenhadas só no topo ou na base, por causa de arredondamento.
- **Leve no RDP:** continua sem sombras e sem animações.

## Server 2012 e PowerShell 3 (12.2)

A suíte agora roda do **Windows Server 2012 (PowerShell 3)** e **2012 R2 (PowerShell 4)** em diante. Não é preciso instalar o WMF 5.1. No PowerShell 5.1, os comandos de antes continuam em uso.

| O que faltava no 2012 | O que a suíte faz lá |
|---|---|
| Compactar (pacote de suporte e coletas) | Usa o ZIP do .NET 4.5, que já vem no Windows |
| Comparar arquivos na atualização da suíte | Calcula o SHA-256 direto no .NET, em qualquer versão |
| Parar serviço sem esperar, buscar o Oracle Client até 6 níveis | Alternativas próprias com o mesmo resultado |
| Tipo de início do serviço (vem vazio) | Lê do registro. Sem isso, um serviço desativado de propósito geraria alerta crítico |
| Mensagem dos eventos em Windows em português (pode vir vazia) | Lê os eventos em en-US e restaura o idioma em seguida |
| Detectar VirtIO | Usa a classe WMI equivalente |
| Defender | Não existe no 2012/2012 R2: as exclusões automáticas não se aplicam |

- **Políticas do Windows 10/2016** (telemetria, Cortana, sugestões, linha do tempo, Game DVR) não são gravadas nem sugeridas no 2012/2012 R2, porque lá não têm efeito.
- **VirtIO:** pacotes mais novos que o 0.1.240 não atendem o 2012/2012 R2. A suíte bloqueia a instalação e avisa.
- **Visual:** o 2012 não tem a fonte de ícones do Windows 10. A interface abre igual, sem os ícones do menu.

## Análise inteligente mais esperta (12.1)

A 12.0 foi revisada (sem erro real encontrado; ganhou proteções extras contra arquivo ausente e falha isolada de uma verificação). A análise agora **cruza sinais** em vez de olhar cada item sozinho:

- **Eventos do Windows (últimos 7 dias):** lê os logs System e Application e liga cada sinal à sugestão certa. Exemplos: erro de heap do Win32k (243) sobe a prioridade do ajuste de heap; travamentos do WinThor (PCSIS*) geram um item com causas prováveis e sobem a exclusão de antivírus; quedas do Spooler sugerem o isolamento de drivers; falta de memória (2004) leva a RAM e o pagefile a Crítico; erros de disco/controladora (129, 153, 7, 51, inclusive VirtIO) viram Crítico; NTFS (55, 98) sugere verificação somente leitura; hora, controlador de domínio, DNS e perfil temporário também são detectados.
- **Tendência pelo histórico (30 dias):** calcula quantos GB o disco perde por dia e **prevê em quantos dias enche** (14 dias ou menos é Crítico). Também avisa se a RAM em uso vem subindo (possível vazamento).
- **Ganho estimado:** cada sugestão mostra o que deve render (por exemplo, MB de RAM liberada pelo StorSvc, pelos navegadores ou pelas sessões desconectadas, GB de disco do hiberfil e dos temporários).
- **Comece por aqui:** as 3 sugestões de maior impacto e menor risco ficam marcadas no topo.
- **Ignorar:** se algo não se aplica ao seu cenário, clique em **Ignorar**. A suíte lembra disso naquele servidor (`C:\ProgramData\WTS_Suite\analise_ignoradas.json`), o item fica apagado no fim da lista e não desconta na pontuação. **Voltar a considerar** desfaz. No console: `I 3,5` ignora e `V 3` volta.
- **Sessões desconectadas:** mostra quanta RAM elas seguram agora, e o limite de 8 h sobe de prioridade quando o valor é alto.
- Cada análise grava um ponto no histórico, então a tendência melhora com o uso.

## Análise inteligente (12.0)

Nova página **Análise inteligente** (logo abaixo do Painel, e botão no Painel). Ela usa tudo o que a suíte já sabe verificar e corrigir:

1. **Analisa** (somente leitura, 1 a 3 minutos): roda as auditorias, **simula** cada módulo de otimização e verifica problemas conhecidos (StorSvc com vazamento, resíduos do V7, RSS desligado, serviços que o V7 desativou, hora fora do domínio, fila de impressão travada, sessões desconectadas sem limite, redirecionamentos bloqueados, exclusões do Defender, disco, memória, reboot pendente, perfis antigos).
2. **Mostra cada problema como uma sugestão**: o que está errado (com os números do servidor), por que importa, o que será feito, o risco (Seguro, Moderado ou Janela de manutenção), quando vale (imediato, logon, reboot) e se afeta quem está conectado. "Ver detalhes" lista cada valor que muda (antes → depois).
3. **Aplica só o que você marcar.** As recomendadas (seguras com usuários conectados) já vêm marcadas. Itens Moderado ou Janela de manutenção ficam desmarcados. O que é decisão sua ou fica fora da suíte aparece como **Manual**, com botão para a página certa.
4. Depois de aplicar, **reanalisa** e mostra a pontuação antes → depois.

As regras levam em conta a RAM, o número de usuários, RDS ou TSplus e o WinThor aberto. Exemplos: o RSS só é aplicado sem ninguém conectado; o StorSvc com processo compartilhado e usuários pede a palavra ISOLAR; o pagefile só é sugerido com memória comprometida alta; o limite de sessões desconectadas (8 h) e as exclusões do Defender nunca vêm marcados.

- **Pontuação (0 a 100):** parte de 100 e desconta por sugestão em aberto (crítico 15, alto 8, médio 4, baixo 1). Ajustes de reboot ou logon contam como resolvidos assim que gravados. A nota de saúde continua existindo e aparece junto.
- **Backup e rollback:** tudo que é aplicado entra em um único backup (`C:\Logs\WTS_Backup`), desfeito pela página Ferramentas > Rollback.
- **Arquivos:** cada análise fica em `C:\Logs\WTS_Analise` (JSON). A página abre mostrando a última análise salva.
- **Console:** opção 22 do menu (lista numerada; `R` aplica as recomendadas ou digite os números).
- **Linha de comando:** `WTS_Suite.ps1 -Acao Analisar` (só analisa e gera o HTML) e `-Acao Analisar -Yes` (aplica só as recomendadas). `-ComWindowsUpdate` inclui atualizações pendentes.
- É um motor de regras local, sem internet nem IA externa: funciona em servidor isolado e nada sai da máquina.
- Versão estável anterior guardada no GitHub, na branch `versao-11.9.2`.

## Visual profissional e revisão (11.9)

- **Identidade Mais Dados:** paleta azul-marinho com azul da marca, marca "mais dados" no menu, no ícone da janela, no Gerenciador de sessões e no relatório do cliente (quando não há arquivo de logo).
- **Logo próprio:** Configurações > Empresa > Logo (PNG/JPG). Sem isso, a suíte usa `logo_maisdados.png` ou `logo.png` deixado na pasta dela. Sem arquivo, desenha a marca em vetor.
- **Paleta em um só lugar:** tabela `$Pal` no topo do `WTS_Suite_GUI.ps1` e do `WTS_Sessoes.ps1`, com uma versão clara e uma escura.
- **Layout:** menu agrupado (Visão geral, Otimização, Manutenção, Segurança, Sistema) com ícones, cabeçalho com descrição da página e status, cartões de indicador com faixa de cor, console de atividades e barra de status com servidor e operador.
- **Controles escuros de verdade:** caixas de seleção, listas suspensas, barras de rolagem, tabelas e dicas no mesmo tema (antes algumas ficavam brancas).
- **Leve no RDP:** sem sombras, transparências ou animações.
- **11.9.2:** tema mais claro (azul-ardósia no lugar do azul-marinho quase preto), a pedido do Ricardo. Mesma paleta na GUI e no Gerenciador de sessões.
- **11.9.1:** corrige o Painel e as Configurações vazios na 11.9 (a variável de cores `$C` colidia com variáveis `$c` das funções, porque o PowerShell não diferencia maiúsculas; agora é `$Pal`). No Gerenciador de sessões, a mesma colisão com `$t` deixava as cores das linhas erradas depois de um logoff em lote.
- **Revisão:** a página Sessões da GUI agora bloqueia logoff/desconexão da sua própria sessão e confere se o ID ainda é do mesmo usuário antes de agir. Lista de processos protegidos igual à do Gerenciador. Status do agendamento saiu da thread da janela (não trava a tela a cada 15 s). "n/d" quando latência ou memória virtual não estão disponíveis. No motor: `Get-History` virou `Get-SuiteHistory` (não sobrepõe o comando do PowerShell) e o corte do histórico não duplica mais o cabeçalho do CSV.

## Gerenciador de sessões (11.8)

Janela própria (`WTS_Sessoes.ps1`), baseada no GerenciadorTS do Ricardo e adaptada ao padrão da suíte. Abre por `ABRIR_GERENCIADOR_SESSOES.bat`, pelo botão na página Sessões e processos ou pela opção 21 do console. Roda em processo separado, então a suíte continua livre.

- **Lista pela API do Windows** (wtsapi32): usuário, domínio, ID, estado, horário de logon, tempo ocioso ou há quanto tempo está desconectada, máquina cliente, número de processos e RAM por sessão. Não depende do idioma do Windows. Só o tempo ocioso das sessões ativas cai para o `quser` quando o Windows não informa, e esse campo não muda com o idioma.
- **Ações**: ver processos (duplo clique), mensagem para os selecionados ou para todos, desconectar, logoff de várias sessões, **logoff das desconectadas há mais de N minutos** (padrão 60; 0 = todas) e reset.
- Pesquisa por usuário, máquina cliente ou domínio. Atualização automática a cada 5 s, e a seleção é mantida.
- Log de todas as ações em `C:\Logs\WTS_Sessoes_acoes.log`, com quem executou.

**Proteções**

- A **sua sessão**, a sessão 0 (serviços), o Listener RDP-Tcp e sessões sem usuário nunca sofrem logoff, reset ou desconexão. Ficam ocultas por padrão e aparecem com o motivo na coluna "Protegida". A sua aparece em azul com "(você)".
- Logoff e reset pedem que você **digite LOGOFF / RESET**. O aviso diz quantas sessões estão ATIVAS, ou seja, com o usuário trabalhando.
- Logo antes de agir, cada sessão é conferida de novo. Se o ID passou para outro usuário (o Windows reaproveita IDs), ou se o desconectado reconectou nesse meio tempo, ela é pulada.
- Encerrar processo pede ENCERRAR e bloqueia processos do sistema e da sessão (csrss, winlogon, explorer, dwm, sihost etc.).
- Durante uma ação em lote, os botões e a atualização automática ficam pausados, para nenhum clique cair na linha errada.

O que mudou em relação ao original: o arquivo estava em codificação antiga e os acentos quebravam (agora é UTF-8 com BOM, sem acentos no código, como o resto da suíte). A busca dava erro em sessões sem usuário. O horário de logon vinha do `quser`, que muda com o idioma. Reabrir a janela na mesma sessão do PowerShell dava erro de tipo duplicado no Add-Type. O reset não conferia se o `rwinsta` tinha funcionado. E nada impedia o logoff da própria sessão do administrador ou de sessões de sistema.

## Upgrades da versão 11.1

1. **Sessões em tempo real**: consumo por usuário e ações com confirmação, todas registradas em log.
2. **Perfis de otimização**: Leve (só ajustes imediatos, TEMP > 14 dias), Padrão (recomendado) e Máximo (pagefile fixo, drivers de impressora Tipo 3 isolados, UWP sem 2º plano, TEMP > 3 dias; o RSS só entra com o servidor vazio). No console: `-Acao Otimizar -Perfil Padrao`.
3. **Agendamento**: tarefa do Windows como SYSTEM, diária ou semanal no horário escolhido. Limpa TEMP antigo de perfis deslogados, roda o diagnóstico, compara com a última otimização e apaga logs da suíte com mais de 60 dias. Não reinicia nada. A suíte é copiada para `C:\ProgramData\WTS_Suite`.
4. **Antes x depois**: ao aplicar, a suíte mede CPU, memória, commit, latência de disco, handles, processos e sessões antes e depois. O relatório mostra a comparação, e os diagnósticos seguintes comparam com essa base.
5. **Pacote para suporte**: zip com logs, relatórios, backups, comparação, systeminfo, serviços, programas, hotfixes, rede e eventos. Não inclui hives nem senhas, mas tem nomes do servidor e de usuários: revise antes de enviar.
6. **Limpeza de perfis**: lista perfis sem uso há X dias, temporários, de contas excluídas ou sem pasta. Perfis carregados, de usuários conectados, do Administrador (-500) e o seu nunca entram, e tudo é conferido de novo na hora de excluir. A exclusão é permanente (pasta e registro), por isso não tem rollback.

## Impressoras antigas em modo isolado (11.4)

`$Cfg_PrintIsolateType3`, que vem ligado no perfil Máximo e também pode ser marcado na página Otimização, coloca os **drivers Tipo 3 (antigos)** em modo **Isolado**. Cada driver passa a rodar no próprio processo, fora do `spoolsv.exe`. Assim, um driver que trava ou vaza memória derruba só ele, e não a impressão de todos os usuários.

- **Método:** é o mesmo do Gerenciamento de Impressão > Drivers > Definir isolamento do driver > Isolado. A suíte grava o valor de servidor `PrintDriverIsolationGroups` pela API do spooler (`SetPrinterData`, documentado no MS-RPRN). O caminho de registro que o V7 usava não fazia efeito.
- **Quais drivers:** os Tipo 3 de terceiros do ambiente x64. Os da Microsoft e o Remote Desktop Easy Print ficam de fora. Um driver que um administrador deixou como "Nenhum" é mantido, a menos que `$Cfg_PrintIsolateIncludeNone` esteja ligado.
- **Política:** se a GPO "Executar drivers de impressão em processos isolados" estiver desativada, o isolamento não vale e a suíte avisa. `$Cfg_PrintIsolationPolicy` liga essa política.
- **Quando vale:** no próximo reinício do Spooler ou reboot. **A suíte não reinicia o Spooler sozinha.**
  - No console, ao final do Aplicar, ela pergunta se você quer reiniciar agora. Com usuários conectados, isso exige digitar REINICIAR.
  - Na interface, use Reparos > Reiniciar o Spooler.
  - Reiniciar interrompe impressões em andamento, e as impressoras redirecionadas somem até cada usuário reconectar.
- **Backup e rollback:** o valor anterior vai para o backup JSON. O Rollback devolve exatamente o que estava antes.

## Reparo do StorSvc (11.7)

Procedimento validado em produção em 08/12/2026, para quando o "Serviço de Armazenamento" (StorSvc) consome muita RAM e CPU.

**Sintomas:**
- No Gerenciador de Tarefas, aparece "Host de Serviço: Sistema Local (Restrito à Rede)" > Serviço de Armazenamento com vários GB de RAM e vários núcleos. No caso real: 15 GB e cerca de 4 núcleos, com handles baixos.
- `Restart-Service` trava em STOP_PENDING.
- `Get-Volume` falha com 0x80041031.
- O log Storsvc/Diagnostic mostra rajadas de eventos 1003.

| Opção | O que faz |
|---|---|
| Diagnóstico (só leitura; também entra no diagnóstico completo) | Mostra PID, caminho e linha de comando do svchost, RAM, CPU (média de núcleos), handles e tipo de início (Auto é anormal). Mostra se o processo é compartilhado e com quais serviços (ex.: UmRdpService, o redirecionamento RDP), rajadas do evento 1003 nas últimas 24 h e o teste do `Get-Volume`. Para a causa raiz: volumes sem letra (VHDX de perfil), cópias VSS, gatilhos (`qtriggerinfo`), recuperação (`qfailure`) e o log do vigia |
| Reparo | `sc config StorSvc type= own start= demand`, encerra o processo travado e religa os serviços que dividiam o processo. O Windows religa o StorSvc sozinho por gatilho. Depois, valida por 1 minuto. **Nunca desabilita o StorSvc** |
| Vigia | Tarefa a cada 5 min como SYSTEM: se o StorSvc passar do limite (padrão 2048 MB), encerra e religa, com log em `C:\Logs\Vigia-StorSvc.log` |

- **Confirmação do reparo:**
  - Na interface, é preciso digitar ISOLAR.
  - No console, também, quando o processo é compartilhado e há usuários conectados. Nos outros casos, o console pede só uma confirmação.
  - Se o processo for compartilhado com o UmRdpService, unidades e impressoras redirecionadas podem sumir até o usuário reconectar. As sessões não caem.
  - Se o mesmo processo tiver um serviço crítico (TermService, RPC, DNS, WMI, rede etc.), o reparo é cancelado.
- **Backup e rollback:** o tipo e o início anteriores do serviço vão para o backup. O Rollback volta com `sc config`.
- **Vigia em pasta protegida:** o script do vigia fica em `C:\ProgramData\WTS_Suite` e não em `C:\Scripts`. Em pastas criadas na raiz do C:, os usuários comuns conseguem alterar arquivos. Como a tarefa roda como SYSTEM, um usuário do RDS poderia trocar o script e ganhar acesso total. O diagnóstico avisa se achar a tarefa antiga `\Vigia-StorSvc` apontando para `C:\Scripts`.
- O vigia só encerra o StorSvc se ele estiver em processo próprio. Se estiver compartilhado, só registra no log, para não derrubar o redirecionamento RDP.

## Instaladores na pasta (11.6)

Deixe os instaladores na mesma pasta do `WTS_Suite.ps1`. A suíte procura pelo padrão do nome, então versões novas funcionam sem mudar o script:

| Padrão | Exemplo | Como instala |
|---|---|---|
| `virt-viewer*.msi` (usa o mais novo) | `virt-viewer-x64-11.0-1.0.msi` | `msiexec /i ... /quiet /norestart`, com log em `C:\Logs` |
| `virtio-win-guest-tools*.exe` (usa o mais novo) | `virtio-win-guest-tools.exe` | `/install /quiet /norestart /log ...`, com log em `C:\Logs` |

- **Quando:** ao **Aplicar** a otimização. No console, a suíte pergunta arquivo por arquivo. Na interface, marque os arquivos na página Otimização. No Simular, eles aparecem como "Oferecer". Com `-Yes`, só instala se `$Install_VirtViewer` / `$Install_VirtIO` estiverem em `$true`.
- **Antes de instalar:** a suíte compara a versão do instalador com a que já está no Windows e pula se a instalada for igual ou mais nova.
- **Virt-Viewer:** não afeta ninguém e não pede reboot.
- **VirtIO (atenção):** o pacote atualiza os drivers de rede (NetKVM), disco e balloon. Ao trocar o driver de rede, **a placa reinicia e o RDP de todos cai por alguns segundos**. Por isso:
  - a suíte só instala se o servidor for VM KVM/QEMU (dispositivos VirtIO presentes);
  - a suíte só instala **sem nenhum usuário conectado**, e confere isso de novo imediatamente antes de instalar. Com usuários conectados, só avisa no relatório. `$VirtIOIgnoreSessions = $true` libera, mas derruba o RDP de quem estiver conectado.
  - Rode na madrugada ou em janela de manutenção, de preferência pelo console local ou pelo console da nuvem, e não por RDP.
- **Reboot:** o VirtIO normalmente pede reboot para os drivers de disco e balloon. **A suíte nunca reinicia**: ela registra a pendência e recomenda reiniciar fora do expediente.
- Os instaladores não ficam no Git. O `.gitignore` bloqueia `*.msi`, `*.msu` e `*.exe`.

## Upgrades da versão 11.2

1. **Histórico e tendência.** Cada diagnóstico, execução agendada e coleta da tarefa de alertas grava uma linha em `C:\Logs\WTS_Historico\Historico_<servidor>.csv`. A página Saúde e histórico e os relatórios mostram gráficos de CPU, memória, commit, disco livre, latência e sessões, com a linha de limite dos alertas.
2. **Alertas por Teams e e-mail.** Uma tarefa como SYSTEM coleta a cada X minutos (padrão 15) e avisa quando passa de um limite: CPU, RAM, commit, disco livre (% ou GB, em todos os discos), latência, número de sessões e serviços que não podem parar (TermService, Spooler, WMI). Repete o mesmo alerta só depois de X horas e avisa quando normaliza. Só lê, não altera nada.
   - Teams: no canal, crie um fluxo do Workflows "Enviar alertas de webhook para um canal" e cole a URL. A mensagem vai em Adaptive Card.
   - E-mail: SMTP, porta, SSL, remetente e destinatários. Se o servidor exigir login, use "Salvar credencial SMTP": a senha fica criptografada com DPAPI da máquina em `smtp.cred.json`, nunca no script nem no JSON.
3. **Relatório para o cliente.** HTML claro, com logo e nome da empresa, nota de saúde de 0 a 100 (com o cálculo explicado), resumo do servidor, pontos de atenção, recomendações, última otimização e gráficos de 30 dias. O botão "Imprimir / salvar em PDF" gera o PDF pelo navegador.
4. **Atualização.** A suíte só procura versão nova na pasta configurada (ex.: `\\servidor\TI\WTS_Suite`) e sempre pede confirmação. Antes de copiar, confere a sintaxe dos .ps1 e, se marcado, a assinatura digital. Os arquivos antigos vão para o backup e voltam pelo Rollback. Para publicar uma versão, copie os arquivos novos para a pasta: a suíte compara a linha `$script:SuiteVersion`.
5. **Oracle e WinThor.** Compara a arquitetura do WinThor (32/64 bits) com o Oracle Client instalado, lê os tnsnames.ora e sqlnet.ora, testa DNS, porta e latência até o banco (e tnsping, se existir), aponta módulos PCSIS sem responder ou com mais de 1 GB e pasta do WinThor em rede.
6. **Antivírus.** Detecta o antivírus e sugere exclusões para o FSLogix (lista oficial da Microsoft), o WinThor, o TSplus e a fila de impressão, conforme o que existe no servidor. No Microsoft Defender, aplica só as linhas selecionadas e confirmadas, com rollback. Outros antivírus só aparecem no relatório. As exclusões do WinThor e do TSplus são prática comum, não documentação do fabricante: confirme com o suporte deles.

### Configuração

Fica em `C:\ProgramData\WTS_Suite\WTS_Suite.config.json` e pode ser editada pela página Configurações ou pelo Bloco de Notas (console, opção 17). A pasta tem dono Administradores e só Administradores e SYSTEM têm acesso, porque as tarefas rodam como SYSTEM a partir dela. Isso impede que um usuário comum do RDS troque o script. A suíte recusa salvar a configuração se encontrar um campo de senha.

## Menu do modo console

| # | Opção | Altera algo? |
|---|---|---|
| 1 | Diagnóstico completo + HTML (hardware, sessões, RDS/TSplus, reboot pendente, config, eventos, AD, impressão, Oracle, Windows Update, WinThor) | Não |
| 2 | Otimização: SIMULAR | Não |
| 3 | Otimização: APLICAR (com backup). No fim, oferece instalar `virt-viewer*.msi` e `virtio-win-guest-tools*.exe` da pasta | Sim, seguro com usuários. O VirtIO só instala sem usuários conectados |
| 4 | Desktop heap / SessionViewSize / TSplus | Sim, vale após reboot |
| 5 | Reparo do Windows: saúde rápida, DISM, SFC, CHKDSK leitura, reset do WU, WMI, fila de impressão, WinSxS, CHKDSK no boot, reinício do Spooler, StorSvc (13 a 16) | Só com confirmação |
| 6 | Domínio: diagnóstico, canal seguro, senha da conta de computador, hora, DNS | Só com confirmação |
| 7 | Logon lento: tempo de GPO por usuário, extensões lentas, perfis temporários/.bak, NTUSER grandes, AppReadiness + zip | Não |
| 8 | BSOD/travamentos + "é seguro reiniciar?" + SFC /verifyonly | Não |
| 9 | RDP: clipboard e redirecionamentos (diagnóstico e liberação) | Só com confirmação |
| 10 | Monitores: rdpclip por usuário, memória/vazamento, consumo por sessão | Não. Encerrar um processo exige digitar ENCERRAR |
| 11 | Rollback de qualquer execução | Desfaz |
| 12 | Abrir a pasta de logs | Não |
| 13 | Pacote para suporte | Não |
| 14 | Agendamento | Cria/remove a tarefa |
| 15 | Limpeza de perfis antigos | Só digitando EXCLUIR |
| 16 | Relatório para o cliente (logo + nota) | Não |
| 17 | Alertas: configuração, teste, tarefa | Cria/remove a tarefa |
| 18 | Oracle e WinThor | Não |
| 19 | Antivírus: exclusões sugeridas | Só no Defender, com confirmação |
| 20 | Verificar atualização da suíte | Só com confirmação |
| 21 | Gerenciador de sessões (abre a janela em outro processo) | Só com confirmação digitada |
| 22 | Análise inteligente: problemas, sugestões e aplicação do que você aceitar | Só o que você escolher, com backup |

## O que a otimização altera (perfil Padrão)

| Ajuste | Quando vale |
|---|---|
| Plano Alto desempenho; hibernação off (libera o hiberfil.sys) | Imediato |
| Desativa e para DiagTrack, dmwappushservice, MapsBroker, RetailDemo, lfsvc, SysMain e serviços Xbox | Imediato |
| Desativa os modelos por usuário OneSyncSvc, PimIndexMaintenanceSvc, MessagingService e BcastDVR | Próximo logon |
| Desativa tarefas de telemetria/CEIP, o Compatibility Appraiser (pico de CPU), Maps e Feedback | Imediato |
| Políticas: telemetria 0, busca sem web/Cortana, sem apps sugeridos, sem animação no 1º logon, Server Manager não abre | Imediato/logon |
| Edge/Chrome sem Startup Boost e sem rodar em 2º plano | Próxima abertura |
| RDP só por TCP (`SelectTransport` = 1, política "Selecionar protocolos de transporte RDP" = Usar somente TCP). Evita tela preta e congelamento causados por UDP em rede ou VPN instável. Vem ligado em todos os perfis, com backup e rollback | Novas conexões. Ninguém cai |
| Win32PrioritySeparation = 0x26 (prioriza os programas das sessões) | Imediato |
| Fair Share de CPU/disco/rede do RDS (só religa se estiver desligado) | Reboot |
| NTFS: LastAccess off; MemoryUsage = 2 só com RAM ≥ 16 GB | Reboot |
| Perfil Default: efeitos visuais leves (mantém o ClearType), sem conteúdo sugerido | Novos perfis |
| TEMP com mais de 7 dias: Windows\Temp, WER e perfis **deslogados** | Imediato |
| Desfaz o que o V7 deixou: autotuning TCP volta a Normal, pasta do SearchApp restaurada, tarefas do Defender religadas, chaves de impressão não documentadas removidas | Imediato/Spooler |

Desligados por padrão (flags): RSS (reativar em janela de manutenção), NetBIOS/LLMNR, 8dot3, isolamento de impressão (política e drivers Tipo 3), pagefile fixo (automático: metade da RAM, entre 8 e 32 GB), apps UWP em 2º plano, DiskSpd, VirtIO.

## Heap / TSplus (opção 4)

- Heap interativo de 20480 para 30720 KB com RAM ≥ 8 GB. SessionViewSize de 104 para 128 MB. Os valores podem ser passados como parâmetro.
- O heap **não interativo é mantido** (768). O script antigo usava 20480, o que consome a sessão 0 a cada serviço.
- O heap é reservado **por sessão** e só ocupa RAM quando é usado. Por isso não é multiplicado por "100 usuários". O relatório mostra uma estimativa de pior caso.
- Com TSplus: o script detecta a instalação e audita o `config.ini`. As linhas `HighDensityMode`/`UseLightShell` **não constam da documentação da TSplus**. Elas não são mais gravadas, e as duplicatas antigas podem ser removidas por flag, com backup. Sem TSplus, só o ajuste de heap é aplicado.

## O que ficou de fora, e por quê

| Item dos scripts antigos | Motivo |
|---|---|
| Desligar RSS, autotuning restrito, Chimney/NetDMA | Piora a rede em VM com várias vCPUs. A suíte **desfaz** isso |
| Desligar NetBIOS/LLMNR | Pode quebrar compartilhamentos por nome curto |
| Desligar WSearch | Deixa a busca do Outlook lenta. Agora só aparece como recomendação |
| Desligar AppReadiness (V3/V4) | Trava o 1º logon de usuários novos. A suíte alerta se estiver desligado |
| LargeSystemCache=1 | Ruim para RDS: tira memória dos aplicativos |
| Apagar o TEMP inteiro, o cache do Chrome e as impressoras dos usuários em HKU | Afeta quem está logado |
| Limpar spool\PRINTERS e reiniciar o Spooler automaticamente | Perde impressões e some com as impressoras redirecionadas. Agora é opção com aviso |
| Renomear o SearchApp, desativar tarefas do Defender, DoSvc, WerSvc, RemoteRegistry | Quebram a busca, a segurança, o Windows Update e o diagnóstico |
| ForceLegacyDriver, DisableServerRendering, SpoolerThreadLimit, PrinterDriverIsolation no caminho errado | Não documentados. Agora são removidos com backup |
| Ajustes visuais só no HKCU do admin | Foram para o perfil Default. Para usuários existentes, use GPO |
| Recompilar todos os .MOF; resetrepository e restart do WMI automáticos | A Microsoft desaconselha. O reset e o restart só rodam com confirmação digitada |
| Senha em texto no Repair-SecureChannel; IP do DC fixo; troca de DNS em todas as placas; MTU e Add-Computer automáticos | Agora usa só Get-Credential, o DNS é por interface com o IP informado e com backup, e a MTU só é diagnosticada. O re-ingresso no domínio não está incluído porque exige reboot |
| Matar processos sozinho (vazamento e rdpclip) | Só monitora. Encerrar um processo exige confirmação digitada e bloqueia processos do sistema |
| Exportar as hives SAM/SECURITY | Contêm hashes de senha |
| Iniciar todos os serviços automáticos parados | Só relata |
| ServicesPipeTimeout, HeapDeCommit, LanmanServer Size, RemoveWindowsStore, logs do Schannel | Ganho duvidoso ou mascaram problemas |

## Validação

Na 13.0, as janelas foram abertas de verdade no Wine (Linux) com PowerShell 7 e dados fictícios: todas as páginas, tema claro e escuro, janela pequena, sem histórico e com falha de coleta, além do Gerenciador de sessões. Os comandos e a sintaxe da interface passaram na checagem de compatibilidade com o PowerShell 3, 4 e 5.1. **Ainda não foi aberta em um Windows Server real.**

Na 12.2, os três `.ps1` (e os trechos que a interface roda em segundo plano) foram conferidos contra os perfis de comandos do Server 2012/PowerShell 3 e do 2012 R2/PowerShell 4 do PSScriptAnalyzer, e as alternativas novas foram testadas isoladamente. **Ainda não foi executada em um Server 2012 real.**

Até a 12.2 não havia como abrir as janelas aqui. Desde a 11.8 (e de novo na 12.0), os três `.ps1` passam no parser do PowerShell, a parte em C# do Gerenciador de sessões compila, e o layout da estrutura WTSINFO confere com o do Windows (216 bytes). O XAML da janela foi validado. Na 12.0 e na 12.1, o motor da análise inteligente foi executado aqui com o Windows simulado (análise, aplicação, backup, reanálise, eventos, tendência e lista de ignoradas). **Antes de usar em produção, abra a interface em um servidor, rode a Análise inteligente sem aplicar nada**, e me mande o log ou um print se algo der erro.
