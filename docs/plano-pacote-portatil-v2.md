# Plano de Implementação v2 — Pacote Portátil Autônomo e Segurança Operacional

> **Documento:** `plano-pacote-portatil-v2.md`  
> **Status:** Aguardando Aprovação Explícita do Usuário (Nenhuma alteração de código realizada)  
> **Versão Anterior Preservada:** `plano-pacote-portatil.md`

---

## 1. Diagnóstico e Análise do Projeto Real

A análise técnica realizada sobre a base de código atual (`composer.json`, `package.json`, `config/backup.php`, `app/Support/BackupRunner.php`, `app/Support/BackupSettings.php`, `iniciar.bat`, `tests/Feature/`) identificou as seguintes premissas e pontos de adaptação obrigatórios:

1. **Compatibilidade de Linguagem e Framework**:
   - `composer.json` exige `"php": "^8.3"` e `"laravel/framework": "^13.17"`. O ambiente de desenvolvimento atual roda PHP 8.5.10.
   - **Fixação do PHP**: A adoção do **PHP 8.4 NTS x64** como versão portátil oficial é 100% compatível com a constraint `^8.3`, suporta todas as dependências de produção do Laravel 13 e possui suporte LTS ativo e maduro pela comunidade PHP Windows.
2. **Compatibilidade de Banco de Dados**:
   - A base atual utiliza MySQL com transações InnoDB, tipos `DECIMAL(12,2)` para valores monetários e queries agregadas com `CAST(ROUND(...) AS SIGNED)`.
   - **Fixação do MySQL**: O **MySQL Community Server 8.4 LTS x64** oferece estabilidade comprovada para modo standalone portátil, suporte estendido de longo prazo (LTS), sem quebra de sintaxe ou de ordenação em relação ao MySQL 9.
3. **Caminhos Absolutos a Serem Portabilizados**:
   - `config/backup.php`: Atualmente define defaults literais `C:\tools\mysql\current\bin\mysqldump.exe` e `C:\tools\mysql\current\bin\mysql.exe`. Devem ser substituídos por resolução dinâmica baseada no `base_path('runtime/mysql/bin/...')`.
   - `iniciar.bat`: Atualmente depende do comando `Get-Service -Name 'MySQL*'` no Windows global. No modo portátil, deve gerenciar o processo local `runtime/mysql/bin/mysqld.exe` sem depender de serviços do sistema operacional.
4. **Cópia de Backup para Destino Extra**:
   - A versão v1 utilizava chamada direta no fluxo HTTP. A v2 adota arquitetura **verdadeiramente assíncrona**, descolando o processo de cópia da requisição web, com timeout isolado, conferência de tamanho e hash SHA-256 duplo.

---

## 2. Estrutura Final da Pasta e do Pacote

A distribuição em `dist/SiteGerencial/` (e compactada em `dist/SiteGerencial.zip`) terá a seguinte organização:

```text
SiteGerencial/
├── runtime/                        <- [NO .GITIGNORE] Binários portáteis independentes
│   ├── php/                        <- PHP 8.4 NTS x64 + php.ini configurado (ext: intl, pdo_mysql, etc.)
│   └── mysql/                      <- MySQL 8.4 LTS x64 limpo (sem docs, sem debug symbols .pdb)
│       ├── bin/                    <- mysqld.exe, mysql.exe, mysqladmin.exe, mysqldump.exe
│       ├── share/                  <- Arquivos de caracteres e mensagens do MySQL
│       └── my.ini                  <- Configuração local portátil (porta 3307, 127.0.0.1, paths relativos)
├── data/                           <- [NO .GITIGNORE] Isolamento físico total dos dados
│   └── mysql/                      <- Criado SOMENTE na primeira execução (InnoDB, tabelas, logs)
├── app/                            <- Código do sistema Laravel 13
├── bootstrap/                      <- Cache de inicialização (limpo de arquivos estáticos residuais)
├── config/                         <- Configurações adaptadas para caminhos portáteis
├── database/                       <- Migrations e seeds
├── public/                         <- Entrada web e assets pré-compilados
│   ├── build/                      <- Compilação do Vite 8 (manifest.json, css, js)
│   ├── favicon.svg, favicon.ico    <- Identidade visual
│   └── icons/site-gerencial.ico    <- Ícone para atalhos
├── resources/                      <- Views Blade e componentes
├── routes/                         <- Definição de rotas
├── storage/                        <- Logs, sessões, frameworks e arquivos de status
├── vendor/                         <- Pacotes PHP de produção (composer install --no-dev -o)
├── backups/                        <- Pasta local de dumps diários (.sql)
├── iniciar.bat                     <- Ponto de entrada: valida integridade, locks, inicia MySQL e Web
├── primeira-execucao.bat           <- Inicializador seguro: provisiona MySQL, gera .env e migra banco
├── parar.bat                       <- Desligamento limpo e atômico (mysqladmin + kill seletivo do PHP local)
├── backup.bat                      <- Disparo manual de backup via runtime portátil
├── agendar-backup.bat              <- Registrador de tarefa do Windows com caminhos da máquina cliente
├── atualizar.bat                   <- Atualizador seguro da aplicação sem perda de dados ou .env
└── criar-atalho.bat                <- Gerador de atalho desktop com ícone SG
```

---

## 3. Os 15 Requisitos Consolidados

### REQUISITO 1 — EMPACOTAMENTO (`scripts/montar-pacote.ps1`)
- **Versões Fixas Oficiais**:
  - PHP: **8.4 NTS x64** (baixado de `windows.php.net/downloads/releases/`).
  - MySQL: **8.4 LTS Community Server ZIP x64** (baixado de `dev.mysql.com/get/Downloads/`).
- **Validação de Hash SHA-256**:
  - Antes de qualquer extração, o script calcula o SHA-256 de cada ZIP baixado e compara estritamente com o hash oficial esperado. Divergência resulta em descarte imediato do arquivo.
- **Configuração do `php.ini`**:
  - Baseado em `php.ini-production`.
  - `extension_dir = "ext"`.
  - Extensões ativas: `curl`, `fileinfo`, `mbstring`, `openssl`, `pdo_mysql`, `mysqli`, `intl`, `bcmath`.
  - `date.timezone = "America/Sao_Paulo"`.
  - `memory_limit = 256M`.
- **Ambiente de Montagem Isolado**:
  - A montagem ocorre em pasta temporária descartável (fora do repositório de desenvolvimento).
  - Laravel empacotado via `composer install --no-dev --optimize-autoloader`.
  - Frontend com `npm run build` garantido.
  - Remoção de arquivos desnecessários do MySQL (arquivos de debug `.pdb`, pastas de testes, include de compilação C++) para manter o ZIP final compacto.
- **Limpeza Absoluta do Pacote**:
  - **NUNCA incluir**: `.env`, `.env.demo`, senhas, dados reais, pasta `data/mysql`, logs, pasta `node_modules`, histórico `.git`, nem backups pré-existentes. O ZIP é gerado estritamente em **BRANCO**.

---

### REQUISITO 2 — PRIMEIRA EXECUÇÃO E PROVISIONAMENTO (`primeira-execucao.bat`)
- **Gatilho**: Invocado pelo `iniciar.bat` apenas quando a pasta `data/mysql` não existir.
- **Proteção contra Sobrescrita**: Se `data/mysql` já existir, o script encerra imediatamente sem tocar em nenhum dado.
- **Controle de Etapas Transacional (`storage/app/.setup-state.json`)**:
  - Registra cada micro-etapa:
    1. `ETAPA_INIT_DIR`: Criação do diretório `data/mysql`.
    2. `ETAPA_MYSQL_INIT`: Execução de `mysqld --no-defaults --initialize-insecure --basedir=... --datadir=...`.
    3. `ETAPA_MYSQL_BOOT`: Inicialização temporária em 127.0.0.1:3307.
    4. `ETAPA_CREDENTIALS`: Geração de senha criptográfica forte (32 caracteres alfanuméricos via `[System.Security.Cryptography.RandomNumberGenerator]`), criação do banco `site_gerencial` e do usuário restrito `site_gerencial_app@127.0.0.1` com privilégios mínimos em `site_gerencial.*`.
    5. `ETAPA_ENV`: Geração do `.env` com porta 3307 e gravação da senha exclusivamente nele.
    6. `ETAPA_MIGRATE`: Execução de `php artisan key:generate --force` e `php artisan migrate --force`.
    7. `ETAPA_CLEANUP`: Limpeza de caches (`config:clear`, `route:clear`, `view:clear`, remoção de arquivos em `bootstrap/cache/*.php`) e encerramento do MySQL temporário.
- **Tratamento de Interrupção**: Se a máquina desligar no meio, a próxima execução lê `.setup-state.json`, detecta exatamente o ponto de parada e efetua a recuperação segura sem duplicar comandos.
- **Privacidade de Credenciais**: A senha gerada nunca é exibida na tela do terminal nem registrada em logs.

---

### REQUISITO 3 — MYSQL PORTÁTIL ISOLADO
- **Parâmetros de Linha de Comando e `my.ini`**:
  - Porta: **3307** fixa.
  - Bind: **127.0.0.1** (sem exposição de portas na rede local).
  - Caminhos relativos: `%~dp0runtime\mysql` (basedir) e `%~dp0data\mysql` (datadir).
  - Tabelas padrão com InnoDB, `default-storage-engine=INNODB`.
  - Configuração de buffers adaptada para consumo moderado de memória (~256MB).
  - Sem instalação de serviços Windows (`mysqld.exe` roda como processo autônomo gerenciado pelos scripts `.bat`).

---

### REQUISITO 4 — DEPENDÊNCIAS DO VISUAL C++ REDISTRIBUTABLE
- **Estratégia Técnica**:
  - Não copiar DLLs soltas indiscriminadamente, evitando conflitos de versão com o sistema operacional.
  - `iniciar.bat` realiza teste prévio de carregamento dos executáveis (`php.exe -v` e `mysqld.exe --help`).
  - Se for detectada ausência do runtime MSVC (código de erro de DLL faltante `0xc0000135` ou `VCRUNTIME140.dll missing`):
    - O script pausa e exibe orientação clara e amigável em português.
    - Fornece o link oficial direto da Microsoft para download do instalador oficial do Visual C++ Redistributable 2015–2022 x64 (`vc_redist.x64.exe`).

---

### REQUISITO 5 — DESLIGAMENTO LIMPO, PIDS E RECUPERAÇÃO DO INNODB
- **Desligamento Seguro (`parar.bat`)**:
  - **MySQL**: Não expõe a senha na linha de comando. Gera um arquivo temporário restrito de opções (`.shutdown.cnf`) contendo credenciais de conexão lidas do `.env`, executa `mysqladmin --defaults-file=.shutdown.cnf shutdown` com timeout de 30 segundos, e apaga o arquivo temporário no bloco de finalização.
  - **PHP / Web**: No arranque do `iniciar.bat`, o PID do processo `php artisan serve` é gravado em `storage/framework/pids/web.pid`. O `parar.bat` lê esse PID específico e encerra exclusivamente ele (`taskkill /PID %PID% /T /F`), **nunca encerrando outros processos PHP ou MySQL globais do computador**.
- **Queda Abrupta e Crash Recovery do InnoDB**:
  - O MySQL 8.4 LTS com InnoDB garante consistência transacional via Redo Log e Undo Log. Em queda de energia ou fechamento forçado, o InnoDB executa o *Crash Recovery* automaticamente no arranque seguinte.
  - O plano prevê teste isolado comprovando que, após `taskkill /F` forçado durante operações de escrita, o banco reinicia, recupera a consistência e os testes unitários permanecem verdes.

---

### REQUISITO 6 — CAMINHOS E VERIFICAÇÕES DE INSTALAÇÃO
- **Boas Práticas de Instalação**:
  - Recomenda-se extrair o sistema em caminho curto de disco interno (ex.: `C:\SiteGerencial` ou `D:\SiteGerencial`).
- **Diagnóstico no `iniciar.bat`**:
  - **Drive Removível**: Detecta se a unidade é do tipo pendrive (`DriveType = 2`) e exibe aviso recomendando copiar para o disco rígido local para evitar lentidão e riscos de desconexão.
  - **Caminhos com Espaços / Caracteres Especiais**: Alerta o usuário caso o caminho contenha caracteres que possam gerar problemas em utilitários externos.
  - **Permissão de Escrita**: Testa permissão de gravação nas pastas `data/`, `backups/` e `storage/`.
  - **Espaço Mínimo em Disco**: Verifica se há pelo menos 500 MB livres para operações de logs e dumps.
  - Os avisos informam e orientam sem impedir a execução quando o ambiente for seguro.

---

### REQUISITO 7 — SISTEMA DE BACKUP E RESTAURAÇÃO PORTÁTIL
- **Resolução de Binários em `config/backup.php`**:
  - Modificado para verificar dinamicamente:
    ```php
    'mysqldump_path' => file_exists(base_path('runtime/mysql/bin/mysqldump.exe'))
        ? base_path('runtime/mysql/bin/mysqldump.exe')
        : env('MYSQLDUMP_PATH', 'C:\\tools\\mysql\\current\\bin\\mysqldump.exe'),
    'mysql_path' => file_exists(base_path('runtime/mysql/bin/mysql.exe'))
        ? base_path('runtime/mysql/bin/mysql.exe')
        : env('MYSQL_PATH', 'C:\\tools\\mysql\\current\\bin\\mysql.exe'),
    ```
- **Porta**: Respeita dinamicamente a porta configurada no `.env` (`DB_PORT=3307`).
- **Agendamento no Cliente (`agendar-backup.bat`)**:
  - Resolve os caminhos absolutos locais da máquina do cliente no momento do agendamento, registrando a tarefa `SiteGerencial-Backup` apontando para o `backup.bat` do pacote com a porta 3307.
- **Salvaguardas de Restauração**: Mantém 100% das salvaguardas (digitar `RESTAURAR`, backup pré-restauração de emergência e migrações automáticas pós-restore).

---

### REQUISITO 8 — ISOLAMENTO DO AMBIENTE DE DESENVOLVIMENTO
- **Proteção Absoluta**:
  - Nenhum teste, script de montagem ou procedimento tocará no serviço `MySQL` de desenvolvimento, no diretório `C:\tools\mysql`, na porta 3306, nem nas tarefas agendadas do desenvolvedor.
  - Testes do pacote serão realizados exclusivamente em subpasta descartável `storage/framework/testing/portable_test_...` com portas e dados dedicados.

---

### REQUISITO 9 — LICENÇAS E CONFORMIDADE
- Inclusão dos textos completos de licenciamento na raiz do pacote e em `runtime/`:
  - `LICENSE-PHP.txt` (PHP License v3.01).
  - `LICENSE-MYSQL.txt` (GPL v2 com FOSS License Exception).
  - `LICENSE-LARAVEL.txt` (MIT License).
- Documentação clara no `README.md` sobre os componentes distribuídos e direitos de redistribuição.

---

### REQUISITO 10 — ROTEIRO DE TESTE DE ACEITE EM AMBIENTE LIMPO
- **Ambiente Recomendado**: Windows Sandbox ou VM limpa com Windows 10/11 (sem PHP, sem MySQL, sem Git, sem Node.js instalados).
- **Roteiro de Validação**:
  1. Copiar `dist/SiteGerencial.zip` para dentro do Windows Sandbox e extrair em `C:\SiteGerencial`.
  2. Executar `iniciar.bat`.
  3. Verificar que `primeira-execucao.bat` roda de ponta a ponta sem erros, gerando `data/mysql` e o `.env` com senha protegida.
  4. Conferir a abertura automática do navegador em `http://127.0.0.1:8000`.
  5. Cadastrar uma venda, uma nota fiscal e uma conta a pagar.
  6. Acessar a Central de Backup (`/configuracoes/backup`), gerar um backup manual e testar a cópia secundária.
  7. Fechar pelo `parar.bat` e verificar encerramento completo dos processos no Gerenciador de Tarefas.
  8. Reabrir pelo `iniciar.bat` e confirmar que todos os dados permanecem íntegros.
- **Declaração de Transparência**: O relatório final discriminará os testes automatizados executados na máquina de desenvolvimento e os testes manuais validados no Sandbox.

---

### REQUISITO 11 — CÓPIA SECUNDÁRIA ASSÍNCRONA COM DUPLO HASH SHA-256
- **Arquitetura Assíncrona sem Redis/Filas Externas**:
  - A requisição HTTP na Central de Backup (`POST /configuracoes/backup/destino/copiar` ou ao final do backup) não fica travada aguardando cópia de disco/rede.
  - Disparo desacoplado no Windows através de processo independente em segundo plano:
    `pclose(popen("start /B \"\" php artisan backup:copy-extra \"{$filename}\"", "r"));`
  - A requisição HTTP retorna instantaneamente com status `"pending"` / `"running"`.
- **Comando Artisan Dedicado (`backup:copy-extra`)**:
  - Executa a transferência com monitoramento de tempo limite (timeout de 120 segundos).
  - Arquivo de status: `storage/app/backup-extra-copy-status.json`.
  - **Conferência Dupla de Integridade**:
    1. `filesize($destino) === filesize($origem)`.
    2. `hash_file('sha256', $destino) === hash_file('sha256', $origem)`.
  - **Descarte de Arquivos Incompletos**: Caso o hash ou tamanho divirjam, o arquivo parcial no destino é **imediatamente excluído** (`@unlink`) e o status é marcado como `'failed'` com descrição do erro.
  - Se a transferência for bem-sucedida, registra `'completed'` com ambos os hashes gravados para auditoria.
- **Interface Web**: A Central de Backup lê o status do JSON. Se estiver em andamento, exibe feedback visual sem congelar a navegação.
- Atualização e expansão de todos os testes em `tests/Feature/BackupRunnerTest.php`.

---

### REQUISITO 12 — ATUALIZAÇÃO SEM PERDA DE DADOS (`atualizar.bat`)
- **Separação Arquitetural entre Core e Dados do Cliente**:
  - **Substituíveis**: `app/`, `bootstrap/`, `config/`, `database/`, `public/build/`, `resources/`, `routes/`, `vendor/`, `runtime/php/`, `runtime/mysql/`.
  - **INVIOLÁVEIS**: `data/mysql/` (todas as tabelas), `.env` (credenciais de produção), `backups/` (histórico de cópias), `storage/app/` (arquivos enviados e estados).
- **Fluxo do `atualizar.bat`**:
  1. Executa `parar.bat` para garantir que o MySQL e o PHP locais não estejam em uso.
  2. Cria **backup preventivo automático** completo da base antes de qualquer alteração (`backups/pre-atualizacao_...`).
  3. Atualiza os arquivos do sistema a partir de um pacote de atualização.
  4. Inicia temporariamente o MySQL portátil na porta 3307 e executa `php artisan migrate --force`.
  5. Limpa caches com `config:clear`, `route:clear`, `view:clear` e remove resíduos em `bootstrap/cache/*.php`.
  6. Encerra o MySQL temporário e notifica o usuário sobre a conclusão bem-sucedida.
  7. Se ocorrer qualquer falha durante as migrações, emite aviso com opção de restauração automática do backup preventivo.

---

### REQUISITO 13 — VERIFICAÇÃO DE INTEGRIDADE PRÉ-INICIALIZAÇÃO
- Antes de iniciar os serviços, o `iniciar.bat` realiza uma checagem preventiva em lista:
  - Presença e executabilidade de `runtime/php/php.exe`.
  - Presença de `runtime/mysql/bin/mysqld.exe`.
  - Extensões PHP obrigatórias (`pdo_mysql`, `mbstring`, `intl`, `openssl`).
  - Integridade do arquivo `.env` (se já concluída a 1ª execução).
  - Espaço disponível em disco (mínimo 500 MB).
  - Disponibilidade da porta 3307 (garante que não haja processo zumbi ocupando a porta).
- Mensagens claras em português informam eventuais inconsistências antes de iniciar o banco, prevenindo corrupção de arquivos.

---

### REQUISITO 14 — IDENTIFICAÇÃO DE ESTADOS E RECUPERAÇÃO AUTOMÁTICA
- O sistema gerencia arquivos de estado para identificar situações anômalas:
  - **Primeira execução incompleta**: detectada via `.setup-state.json`. Se o processo parou no meio, retoma a partir da etapa pendente.
  - **Instância MySQL ativa sem servidor web**: detectada pelo teste da porta 3307 e leitura dos PIDs.
  - **Atualização interrompida**: detectada pela presença do marcador `.updating`. O sistema finaliza a limpeza ou orienta a restauração do backup preventivo.
  - **Cópia secundária travada**: se o processo de cópia morrer sem atualizar o status, o sistema detecta que o PID não existe mais e marca como falha.

---

### REQUISITO 15 — BLOQUEIO DE INSTÂNCIAS DUPLICADAS (LOCK FILE)
- **Arquivo de Bloqueio**: `storage/framework/locks/instance.lock`.
- **Funcionamento**:
  - Ao iniciar, o `iniciar.bat` verifica se `instance.lock` existe.
  - Se existir: lê o PID registrado e checa via `tasklist /FI "PID eq %PID%"` se o processo ainda está ativo.
  - Se estiver ativo: emite aviso informativo em português *"O Site Gerencial já está em execução nesta pasta."* e encerra a nova chamada sem conflito.
  - Se o processo não existir mais (fechamento forçado anterior): detecta *stale lock*, remove o arquivo com segurança e prossegue com a inicialização.
  - No encerramento pelo `parar.bat`, o arquivo de lock é removido de forma limpa.
  - Como o lock reside dentro da própria pasta da aplicação, diferentes cópias do sistema podem rodar isoladamente sem interferência mútua.

---

## 4. Sequência Técnica de Implementação e Commits

Cada etapa será implementada de maneira estritamente modular, executando `vendor/bin/pint --dirty --format agent`, `php artisan test --compact` e `npm run build` antes de cada commit individual (sem push):

| Etapa | Escopo | Descrição do Commit |
| :---: | :--- | :--- |
| **1** | Requisito 11 | `feat(backup): implement asynchronous extra destination copy with sha256 verification` |
| **2** | Requisito 7 | `feat(config): enable dynamic runtime path resolution for portable mysql and mysqldump` |
| **3** | Requisito 1 e 9 | `feat(runtime): create portable packaging script with sha256 verification and licenses` |
| **4** | Requisitos 2, 3, 4 | `feat(ops): add portable first-run initialization and runtime credential setup` |
| **5** | Requisitos 5, 13, 15 | `feat(ops): implement portable startup, graceful shutdown and instance lock controls` |
| **6** | Requisitos 12, 14 | `feat(ops): add safe application update script and automatic recovery mechanisms` |
| **7** | Requisito 8 | `test(ops): add automated isolation and crash recovery tests for portable runtime` |
| **8** | Requisitos 9, 10 | `docs: document portable runtime, operating instructions and sandbox acceptance guide` |

---

## 5. Riscos Técnicos e Mitigações

1. **Risco de Download de Binários Externos no Script de Montagem**:
   - *Mitigação*: O script `montar-pacote.ps1` possui hashes SHA-256 fixos e pré-validados. Se a conexão falhar ou o hash divergir, o processo aborta sem gerar pacote inválido.
2. **Risco de Portas Concorrentes (3307)**:
   - *Mitigação*: A checagem de porta testa antes de subir o MySQL portátil; se 3307 estiver ocupada por software de terceiros, o script informa a colisão antes de corromper o socket.
3. **Risco de Queda Abrupta em Escrita no InnoDB**:
   - *Mitigação*: O MySQL 8.4 LTS é configurado com `innodb_flush_log_at_trx_commit=1` e *Doublewrite Buffer* ativo, garantindo recuperação automática no próximo arranque.

---

## 6. Decisões Submetidas à Aprovação

1. **Aprovação da Versão do MySQL e PHP**:
   - PHP: **8.4 NTS x64**
   - MySQL: **8.4 LTS ZIP x64**
2. **Mecanismo Assíncrono da Cópia Secundária**:
   - Processo descolado em background via CLI Artisan `backup:copy-extra` com monitoramento por arquivo de status JSON (dispensando Redis/filas externas pesadas).
3. **Mecanismo de Lock e Atualização**:
   - Lock local por arquivo de PID (`instance.lock`) e script de atualização `atualizar.bat` preservando banco e `.env`.

---

**Aguardando a sua análise e aprovação explícita ("Aprovado") para iniciar a execução da Etapa 1.**
