# Site Gerencial — Prompt da fase 3 (central de backup, rodapé, ícone e correções)

*Para o agente de implementação. Leia tudo antes de agir. NÃO altere nenhum arquivo antes de o plano (seção 2) ser aprovado. Atualizado em 20/11/2026.*

## 1. Contexto e regras

- Continuação de `docs/CORRECOES.md`. As regras da seção 1 dele continuam valendo. Resumo: o banco real `site_gerencial` nunca recebe comando destrutivo; migrations só novas, com backup validado antes de migrar o banco real; testes só em `site_gerencial_test`; não ler nem commitar `.env`; sem dependências novas; white label (nenhum nome de empresa ou do ramo); código em inglês e interface em português do Brasil; cores só pelos tokens; sem exclusão de registros de negócio; ler o arquivo real antes de editar.
- Mudança desta fase: **COMMIT AUTORIZADO**. Um commit por item, só com testes e build verdes, mensagem no padrão `tipo(escopo): descrição`. Adicione arquivos específicos; nunca `.env`, `.env.demo`, `backups/`, `vendor`, `node_modules`, `public/build`, `storage/logs` nem `storage/app/backup-settings.json`. Sem amend, rebase, reset ou force. **SEM push.**
- **REGRA CRÍTICA NOVA**: durante o desenvolvimento, NUNCA execute uma restauração (nem a função nova, nem `mysql < dump`) contra `site_gerencial`. Nos testes automáticos use `Process::fake()`. Manualmente, só contra `site_gerencial_demo` (instância com `APP_ENV=demo`, porta 8001).
- Estado atual: 182 testes passando; `backup.bat` validado de ponta a ponta; migrations de cancelada aplicadas no banco real; o agendamento diz sucesso, mas a tarefa não aparece no Agendador (Item 2).

## 2. FASE 0 — Plano para aprovação (sem alterar nada)

1. Rode `git status`, `php artisan test --compact` e `npm run build` e informe os resultados.
2. Para CADA item (1 a 6) informe: diagnóstico confirmado (arquivo e trecho), solução, arquivos criados e alterados, rotas novas, testes, verificação manual e riscos. No Item 4 (restauração) detalhe COMO cada salvaguarda da lista será garantida.
3. Informe a ORDEM (sugestão na seção 9) e liste discordâncias e ambiguidades. Pergunte em vez de decidir sozinho.
4. PARE e aguarde a minha resposta 'aprovado'. O plano será revisado antes. Depois, execute na ordem aprovada, um item por vez: testes, build e commit ao fim de cada um; se algo falhar ou contradisser este documento, pare e pergunte.

## 3. Item 1 — Hora do último backup errada

Defeito: o aviso mostra 11:40 para um backup feito às 08:40 (3 horas a mais, o que indica UTC exibido como se fosse horário local). Provável causa: `BackupStatus` cria o Carbon a partir da data de modificação do arquivo sem o fuso do app.

Correção:

- Criar o Carbon com `Carbon::createFromTimestamp($mtime, config('app.timezone'))` (ou converter com `setTimezone`). Exibir sempre no fuso do app (America/Sao\_Paulo).
- Calcular 'hoje' e 'há N dias' pela diferença de DATAS no fuso do app (início do dia), não por múltiplos de 24 horas.
- Testes (`travelTo` e `touch` com data): backup às 23:30 locais = 'hoje'; às 00:10 locais = 'hoje'; de ontem às 23:50 = 'há 1 dia'; a hora exibida bate com o fuso configurado.

## 4. Item 2 — Agendamento não aparece no Agendador de Tarefas

Defeito: `agendar-backup.bat` imprime SUCESSO, mas o usuário não encontra a tarefa 'SiteGerencial-Backup'.

Diagnóstico obrigatório ANTES de corrigir (mostre a saída no plano): `Get-ScheduledTask -TaskName 'SiteGerencial-Backup'`, `Get-ScheduledTaskInfo -TaskName 'SiteGerencial-Backup'` e `schtasks /Query /TN SiteGerencial-Backup /V /FO LIST`. Informe o `TaskPath`, o usuário da tarefa e se o script confere o resultado.

Correção (depois do Item 3, para agendar o comando final):

- O script NÃO imprime sucesso sem consultar a tarefa logo depois de criá-la: imprime caminho, usuário, próxima execução e estado; se não achar, falha com mensagem clara. O script de remoção confere do mesmo jeito.
- A ação define `WorkingDirectory` = raiz do projeto (tarefas começam em System32 e caminhos relativos quebram) e usa caminhos ABSOLUTOS entre aspas, inclusive o do PHP, resolvido na hora do agendamento (`(Get-Command php).Source`). Executa `php artisan backup:run --auto`.
- `TaskPath` explícito, usuário atual, `LogonType Interactive`, `RunLevel Limited` (sem exigir administrador), `StartWhenAvailable`, permitir iniciar e continuar na bateria.
- Teste real: `Start-ScheduledTask`, aguardar e confirmar novo `.sql`, linha no `backups/backup.log` e `LastTaskResult` igual a 0. Informe a saída.
- README: onde achar a tarefa (Agendador de Tarefas, Biblioteca; atualizar com F5) e como conferir pelo PowerShell.

## 5. Item 3 — Central de backup

Objetivo: um único motor de backup usado pelo comando, pela tela e pelo agendamento, com destino extra configurável (pendrive, pasta de nuvem ou rede).

**a) Motor único.** `App\Support\BackupRunner` (justificado: três usos) com `run()`, `validate($path)`, `list()` e `rotate()`. Comando `php artisan backup:run {--auto}`. `backup.bat` passa a chamar o comando (interativo com `pause`; modo `auto` sem pause e com log em `backups/backup.log`).

**b) Dump.** `mysqldump` pela facade `Process`, comando em ARRAY (sem shell), `--result-file=<arquivo>`, senha pela variável de ambiente `MYSQL_PWD` do processo (nunca na linha de comando), credenciais vindas de `config('database.connections.mysql')`. Se o `mysqldump` 9.7 não aceitar `MYSQL_PWD`, usar arquivo temporário `--defaults-extra-file` em `storage`, criado só para a execução e apagado em `finally`. Assim o arquivo `.site_gerencial_mysql.cnf` deixa de ser necessário (atualizar README e remover o modelo do script). Manter as opções já validadas (`--no-tablespaces --set-gtid-purged=OFF --loose-skip-masking-policies --default-character-set=utf8mb4`) e o fallback sem `--single-transaction`. Localizar o executável: `MYSQLDUMP_PATH` em `config/backup.php`, senão PATH, senão a pasta de instalação do MySQL em Arquivos de Programas.

**c) Nome e escopo.** `{database}_AAAA-MM-DD_HHMM.sql` (hora no fuso do app). `BackupStatus` e a lista reconhecem SOMENTE nomes que casam exatamente com `{banco-atual}_AAAA-MM-DD_HHMM.sql` (regex), para o banco real nunca confundir arquivos do `_demo`. Validação: maior que 0 bytes, 'Dump completed' no final e CREATE TABLE das 4 tabelas de negócio; se falhar, apagar o parcial. Manter os 30 mais recentes.

**d) Destino extra opcional.** Configurações em `storage/app/backup-settings.json` (fora do git; adicionar ao `.gitignore`) com `extra_path`. O backup SEMPRE grava primeiro na pasta local `backups/` (obrigatória) e depois copia para o destino extra se estiver disponível. Pendrive ausente = backup local OK mais aviso 'cópia extra não realizada' no log e na tela; nunca falha por isso. Rotação de 30 também no destino extra.

**e) Página `/configuracoes/backup` (`backup.settings`)**, mesmo visual (`x-page-header`, `x-card`, `x-alert`, `x-flash`):

1. Cartão de estado: último backup (data e hora no fuso do app), tamanho, há quanto tempo e nível de alerta.
2. 'Fazer backup agora' (POST `backup.run`, com `SubmissionGuard` e `data-loading-text` 'Gerando backup...'), resultado em `x-flash`.
3. Destino extra: campo de caminho absoluto; lista de unidades removíveis detectadas (PowerShell `Get-CimInstance Win32_LogicalDisk` com `DriveType` 2; falha = lista vazia) com botão para escolher uma e usar a subpasta `SiteGerencialBackups`; 'Testar destino' (grava e apaga um arquivo pequeno, com limite de tempo curto); 'Remover destino extra'. Validar: caminho absoluto, diferente da pasta local e gravável.
4. Lista dos últimos 50 backups locais: data e hora, tamanho, selo 'validado' e ação Restaurar (Item 4).
5. Estado do agendamento, somente leitura (PowerShell `Get-ScheduledTask` e `Get-ScheduledTaskInfo` de 'SiteGerencial-Backup': existe, próxima execução, último resultado), com instrução de usar `agendar-backup.bat` quando não existir.

**f) Robustez.** Rodapé, dashboard e `BackupStatus` leem SOMENTE a pasta local. O destino extra (pode ser rede desconectada, que trava) só é tocado em `backup:run` e na tela de configurações, com limite de tempo.

**g) Acesso.** Link no rodapé (Item 5) e no aviso do dashboard; fora da navbar dos módulos.

Testes: runner com `Process::fake` (comando em array, senha só no ambiente, fallback sem `single-transaction`, validação, rotação, regex ignorando arquivos `_demo`); cópia extra (disponível, ausente, igual à pasta local); validação do caminho; rotas e telas; comando `backup:run`; leitura do agendamento por fake.

## 6. Item 4 — Restauração pela interface (com salvaguardas)

Risco: restaurar substitui TODOS os dados e o sistema não tem login. Só implementar com TODAS estas salvaguardas:

1. O usuário escolhe um arquivo DA LISTA; o nome é validado contra a lista e contra o regex. Nunca caminho livre; sem path traversal.
2. Tela de confirmação própria (`backup.restore.confirm`) com `x-alert` danger 'A restauração substitui TODOS os dados atuais', mostrando data e tamanho do arquivo.
3. Exige digitar RESTAURAR (comparação exata, validada no servidor).
4. Antes de restaurar, cria um backup de segurança `{database}_pre-restauracao_AAAA-MM-DD_HHMM.sql`, validado pelas mesmas regras; se falhar, aborta sem tocar nos dados. Esses arquivos não entram na rotação dos 30, aparecem na lista com selo 'pré-restauração' e não contam como 'último backup'.
5. Execução com o cliente `mysql` pela facade `Process` (comando em array, `--default-character-set=utf8mb4`, senha como no Item 3), com limite de tempo, registrando em `backups/backup.log`.
6. Depois de restaurar, rodar `php artisan migrate --force` (aditivo), para que dumps antigos, sem colunas novas, voltem compatíveis; informar o resultado.
7. A tabela de sessões pode ser sobrescrita: após restaurar, redirecionar à central de backup com mensagem e tratar erro 419 pedindo para recarregar.
8. Falha no meio: mensagem clara apontando o arquivo de segurança e como voltar a ele (ação Restaurar nele mesmo).
9. Testes automáticos nunca usam binários reais (`Process::fake`); desenvolvimento manual só no `_demo` (regra crítica da seção 1).

Testes: nome fora da lista ou com travessia recusado; sem digitar RESTAURAR recusa; falha no backup de segurança aborta; fluxo feliz chama dump de segurança, `mysql` e `migrate` na ordem; arquivo inválido (sem 'Dump completed') recusado.

## 7. Item 5 — Relógio de backup no rodapé

- Componente `x-backup-indicator` dentro do rodapé, ANTES do crédito 'MADE BY', colado a ele (mesma linha, separador discreto).
- Ícone de relógio (novo `x-icons.clock`, mesmo padrão dos outros) e texto curto ('Backup hoje 08:40', 'Backup há 3 dias', 'Sem backup'). Em telas pequenas, só o ícone, com `title` e `aria-label` completos.
- Cor por nível: até 2 dias verde (`grn`), 3 a 7 dias amarelo (`yel`), mais de 7 dias ou nenhum vermelho (`red`), com variantes legíveis sobre o fundo escuro do rodapé nos dois temas (3:1 para o ícone, 4,5:1 para o texto), sem hex solto.
- Clique leva a `backup.settings`. Usa `BackupStatus` (só pasta local; nunca lança erro, nem sem a pasta).
- Manter o aviso do dashboard com link para a central.
- Testes: renderização por nível, link, texto no fuso correto, sem erro quando a pasta não existe.

## 8. Item 6 — Ícone do app e atalho

- Arquivo `.bat` não aceita ícone: o ícone vai no ATALHO do Windows e no favicon do site.
- Arte: a marca 'SG' do cabeçalho (quadrado azul arredondado, 'SG' branco em monoespaçada em negrito, borda branca e sombra deslocada azul-clara, como `.starter-mark`).
- Criar `public/favicon.svg`; gerar `public/favicon.ico` (substituir o arquivo vazio padrão do Laravel) e `public/icons/site-gerencial.ico` (multi-tamanho 16, 32, 48, 64, 128 e 256, PNG embutido) com `scripts/gerar-icone.ps1`, usando só o .NET do Windows (System.Drawing), sem dependências. Parâmetros `-Initials` (padrão SG) e `-Color` (padrão #2563eb), para o white label. No `layout.blade.php`: `<link rel='icon' href='/favicon.svg' type='image/svg+xml'>` e `<link rel='icon' href='/favicon.ico' sizes='any'>`.
- `criar-atalho.bat` (chama `scripts/criar-atalho.ps1`): cria na Área de Trabalho 'Site Gerencial.lnk' apontando para `iniciar.bat`, com pasta de trabalho na raiz do projeto, `IconLocation` no `.ico` e janela NORMAL (não minimizada, para o usuário ver avisos). Não versionar o `.lnk`.
- README: como criar o atalho, como fixar na barra de tarefas (botão direito, Fixar) e o aviso de que a janela preta não pode ser fechada.
- Opcional, só se couber: atalho de demonstração com o selo 'DEMO'.
- Atualizar a lista de personalização com os arquivos do ícone.
- Testes: `public/favicon.ico` não vazio e o layout referencia o favicon; a geração do ícone é verificada manualmente (informe os tamanhos dos arquivos).

## 9. Ordem sugerida e documentação

Ordem: Item 1 (hora), Item 3 (central e comando), Item 2 (agendamento, já com o comando final), Item 5 (rodapé), Item 4 (restauração), Item 6 (ícone e atalho), documentação. Motivo: o agendamento precisa chamar o comando definitivo; o rodapé e a restauração dependem da central.

Documentação ao final: README (central de backup, destino extra, restauração e seus riscos, agendamento e onde ver a tarefa, ícone e atalho, remoção do arquivo `.cnf`), `docs/*.md`, `MVP.MD` e lista de personalização.

## 10. Critérios de pronto

Todos os testes verdes e `npm run build` ok; hora do backup correta no fuso do app; tarefa agendada visível no Agendador e executada com sucesso pelo `Start-ScheduledTask`; backup manual, automático e com cópia extra funcionando; restauração com todas as salvaguardas e testada só no `_demo` e com `Process::fake`; relógio no rodapé legível nos dois temas; ícone no favicon e no atalho; README completo; um commit por item; nenhum push; nenhum nome de empresa no repositório.
