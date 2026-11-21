# Plano de Implementação — Pacote Portátil Autônomo e Cópia Verificada

Este plano detalha a arquitetura, etapas e procedimentos para transformar o **Site Gerencial** em uma aplicação **100% autônoma e portátil** (Opção A: PHP e MySQL embutidos na pasta), além de refinar a cópia para destino secundário com processo em segundo plano e conferência de hash SHA-256.

Nenhuma alteração de código ou configuração será executada antes da sua aprovação explícita.

---

## 1. Visão Geral da Arquitetura Portátil

O objetivo é permitir que a pasta gerada (`dist/SiteGerencial/` ou descompactada de `dist/SiteGerencial.zip`) funcione em **qualquer computador com Windows** sem necessidade de instalar PHP, MySQL Server ou Composer no sistema operacional hospedeiro.

```
SiteGerencial/
├── runtime/                        <- [NO .GITIGNORE] Binários portáteis
│   ├── php/                        <- PHP 8.4 ou 8.5 NTS x64 + php.ini configurado
│   └── mysql/                      <- MySQL 8.4 LTS ou 9.x ZIP x64 (binários limpos)
│       ├── bin/                    <- mysqld.exe, mysql.exe, mysqladmin.exe, mysqldump.exe
│       └── share/                  <- Mensagens e charsets do MySQL
├── data/                           <- [NO .GITIGNORE]
│   └── mysql/                      <- Criado APENAS na primeira execução (InnoDB, bases)
├── app/, config/, database/, ...   <- Código da aplicação Laravel 13
├── vendor/                         <- Dependências PHP de produção (--no-dev --optimize-autoloader)
├── public/build/                   <- Assets compilados pelo Vite
├── backups/                        <- Pasta local de dumps
├── iniciar.bat                     <- Ponto de entrada único (detecta 1ª execução, inicia MySQL e Web)
├── primeira-execucao.bat           <- Inicializa banco, usuário aleatório, .env e migrations
├── parar.bat                       <- Encerra o MySQL e o servidor Web de forma limpa
├── backup.bat                      <- Executa dump usando os binários do runtime
├── agendar-backup.bat              <- Agenda tarefa no Windows apontando para caminhos do cliente
└── criar-atalho.bat                <- Cria atalho na Área de Trabalho com ícone oficial
```

---

## 2. Detalhamento dos 11 Requisitos

### Requisito 1: Pacote Separado do Repositório (`montar-pacote.ps1`)
- **Regras de versionamento**: `runtime/`, `data/` e `dist/` adicionados ao `.gitignore`. O repositório Git continuará leve, contendo apenas o código-fonte, scripts de automação e documentação.
- **Script `scripts/montar-pacote.ps1`**:
  1. Baixa o **PHP NTS x64** oficial de `windows.php.net/downloads/releases/` (ex.: PHP 8.4 NTS x64).
  2. Baixa o **MySQL Community Server ZIP x64** oficial de `dev.mysql.com/get/Downloads/` (e.g. MySQL 8.4 LTS ZIP ou 9.x ZIP).
  3. **Validação criptográfica rigorosa**: calcula o hash SHA-256 de cada arquivo baixado contra o hash oficial publicado. Se divergir, aborta imediatamente e apaga o download corrompido.
  4. Extrai para `runtime/php/` e `runtime/mysql/`.
  5. Configura `runtime/php/php.ini` a partir do `php.ini-production`:
     - `extension_dir = "ext"`
     - Extensões ativadas: `curl`, `fileinfo`, `mbstring`, `openssl`, `pdo_mysql`, `mysqli`, `intl`, `bcmath`.
     - `date.timezone = "America/Sao_Paulo"`.
     - `memory_limit = 256M`.
  6. Prepara a pasta de distribuição limpa:
     - Executa `composer install --no-dev --optimize-autoloader` em pasta de montagem.
     - Executa `npm run build` para garantir que `public/build/` está completo.
     - Remove arquivos desnecessários do MySQL (como `.pdb`, pastas de testes e debug) para economizar centenas de megabytes.
  7. Gera `dist/SiteGerencial.zip` em **BRANCO** (sem banco de dados, sem `.env` preenchido, sem backups e sem logs).
  8. Exibe na tela as versões exatas e o tamanho final medido do ZIP gerado.

---

### Requisito 2: Primeira Execução e Provisionamento Automático (`primeira-execucao.bat`)
- **Garantia de integridade**: O pacote `dist/SiteGerencial.zip` **NUNCA** conterá dados ou a pasta `data/mysql`.
- **Fluxo do `primeira-execucao.bat`** (chamado automaticamente pelo `iniciar.bat` quando `data/mysql` não existir):
  1. Cria a pasta `data/mysql`.
  2. Executa a inicialização do MySQL sem senha de root:
     ```cmd
     "%~dp0runtime\mysql\bin\mysqld.exe" --no-defaults --initialize-insecure --basedir="%~dp0runtime\mysql" --datadir="%~dp0data\mysql"
     ```
  3. Inicia uma instância temporária do MySQL na porta 3307:
     ```cmd
     start /b "" "%~dp0runtime\mysql\bin\mysqld.exe" --no-defaults --port=3307 --bind-address=127.0.0.1 --basedir="%~dp0runtime\mysql" --datadir="%~dp0data\mysql"
     ```
  4. Aguarda a porta 3307 responder via script PowerShell / TCP socket.
  5. Gera uma senha criptográfica forte e aleatória (32 caracteres alfanuméricos) via PowerShell:
     `$pwd = [System.Web.Security.Membership]::GeneratePassword(32, 4) -replace '[^a-zA-Z0-9]','X'` (sem caracteres especiais que causem problemas em .bat).
  6. Conecta como root local e executa os comandos SQL de criação segura:
     - Cria o banco `site_gerencial`.
     - Cria o usuário `site_gerencial_app` restrito a `127.0.0.1`.
     - Define senha segura para o usuário e para o root.
     - `FLUSH PRIVILEGES;`.
  7. Cria o `.env` da aplicação a partir do `.env.example`:
     - `DB_HOST=127.0.0.1`, `DB_PORT=3307`, `DB_DATABASE=site_gerencial`, `DB_USERNAME=site_gerencial_app`, `DB_PASSWORD=<senha_gerada>`.
     - `BACKUP_RESTORE_ENABLED=false`.
  8. Gera a chave da aplicação: `php artisan key:generate --force`.
  9. Executa as migrações: `php artisan migrate --force`.
  10. Limpa todos os caches: `php artisan config:clear`, `php artisan route:clear`, `php artisan view:clear`, e apaga eventuais arquivos residuais em `bootstrap/cache/*.php`.
  11. Encerra a instância temporária do MySQL via `mysqladmin shutdown`.
  12. **Segurança**: Em nenhum momento a senha gerada é exibida na tela do terminal nem gravada em logs; fica armazenada exclusivamente dentro do `.env` local.

---

### Requisito 3: MySQL Portátil Isolado
- Porta fixa: **3307** (evitando qualquer conflito com o MySQL 3306 instalado no computador do desenvolvedor ou do cliente).
- Interface: `--bind-address=127.0.0.1` (nunca aceita conexões externas de rede).
- Caminhos 100% relativos baseados no `%~dp0` do arquivo `.bat`.
- Sem registro de serviços no Windows (`mysqld --install` não é chamado; roda em modo processo autônomo).

---

### Requisito 4: Dependências do Visual C++ Redistributable
- Assegurar a presença das DLLs essenciais da Microsoft (`vcruntime140.dll`, `vcruntime140_1.dll`, `msvcp140.dll`) ao lado de `php.exe` e `mysqld.exe`.
- **Verificação no `iniciar.bat`**: Antes de iniciar, o script verifica se as DLLs do runtime do C++ estão operacionais. Caso haja qualquer falha de carregamento, exibe mensagem clara e amigável em português explicando a necessidade do componente oficial e fornecendo o link de download direto da Microsoft.

---

### Requisito 5: Desligamento Limpo e Queda Abrupta
- **Script `parar.bat`**:
  - Executa:
    ```cmd
    "%~dp0runtime\mysql\bin\mysqladmin.exe" --host=127.0.0.1 --port=3307 -u site_gerencial_app -p<senha> shutdown
    ```
    (lendo a senha do próprio `.env` sem intervenção do usuário).
  - Encerra os processos do PHP (`php.exe`) associados à pasta do projeto.
- **Detecção no `iniciar.bat`**:
  - Antes de iniciar, testa a porta 3307. Se já estiver respondendo, não tenta subir outro `mysqld.exe`.
- **Comportamento em Queda Abrupta (Crash/Queda de Energia)**:
  - O MySQL utiliza por padrão o motor **InnoDB**, que possui o mecanismo de *Write-Ahead Logging* (`ib_logfile0` / Redo Log) e *Doublewrite Buffer*.
  - Em reinício após fechamento forçado (ex.: fechar a janela do terminal no "X" ou desligar o PC), o InnoDB detecta a inconsistência automaticamente no arranque e executa o **Crash Recovery** (aplica o redo log e faz rollback de transações não confirmadas).
  - Realizaremos um teste simulado de queda forçada (`taskkill /f /im mysqld.exe`) durante escrita para registrar e relatar o resultado exato da recuperação do InnoDB.

---

### Requisito 6: Instalação no Disco e Avisos de Caminho
- **Boas práticas recomendadas**: O sistema deve ser extraído em um caminho curto no disco interno (ex.: `C:\SiteGerencial` ou `D:\SiteGerencial`), sem espaços ou acentos.
- **Validações no `iniciar.bat`**:
  1. **Aviso de Pendrive/Unidade Removível**: Detecta se a letra da unidade (`%~d0`) corresponde a um drive do tipo `DriveType = 2` (Removível). Se for pendrive, emite alerta recomendando copiar a pasta para o disco local (`C:` ou `D:`) antes de executar, evitando degradação de desempenho e corrupção por ejeção acidental.
  2. **Aviso de Caminho Longo / Espaços**: Verifica o tamanho do caminho completo. Se exceder limites ou contiver espaços não recomendados, avisa o usuário.

---

### Requisito 7: Backups, Agendamento e Restauração com Caminhos Relativos
- **`config/backup.php`**:
  - Configurado com resolução dinâmica: se `runtime/mysql/bin/mysqldump.exe` existir na pasta do projeto, ele tem prioridade sobre caminhos fixos de sistema.
  - Porta padrão do backup configurada para `env('DB_PORT', 3307)`.
- **`agendar-backup.bat`**:
  - Executado na máquina final pelo usuário.
  - Resolve os caminhos absolutos locais daquela máquina específica (`%~dp0runtime\php\php.exe` e `%~dp0backup.bat`) e cria a tarefa agendada apontando para a porta 3307.

---

### Requisito 8: Segurança Estrita do Ambiente de Desenvolvimento
- NENHUM teste tocará no MySQL instalado em `C:\tools\mysql`, nem no serviço existente `MySQL`, nem no banco `site_gerencial` de desenvolvimento, nem em tarefas existentes no Agendador de Tarefas do desenvolvedor.
- Qualquer teste de empacotamento ou primeira execução será realizado em pasta temporária isolada (`storage/framework/testing/portable_test_...`) usando porta 3307 e seu próprio diretório temporário `data/mysql`.

---

### Requisito 9: Licenças de Terceiros e Documentação
- Incluir na raiz do pacote e em `runtime/`:
  - Licença do PHP (`PHP License v3.01`).
  - Licença do MySQL Community Server (`GPL v2` com exceções FOSS).
- Documentar no `README.md` a relação de dependências embutidas e seus respectivos termos de licença, destacando que a decisão comercial sobre redistribuição é prerrogativa do proprietário do software.

---

### Requisito 10: Roteiro de Teste de Aceite em Ambiente Limpo
- Elaborar roteiro detalhado para execução no **Windows Sandbox** ou Máquina Virtual (Windows 10/11 limpo sem PHP, MySQL ou Node.js):
  1. Extrair o arquivo `SiteGerencial.zip` em `C:\SiteGerencial`.
  2. Executar `iniciar.bat`.
  3. Comprovar:
     - Execução automática do `primeira-execucao.bat`.
     - Inicialização sem erros do MySQL 3307 e PHP local.
     - Abertura do navegador em `http://127.0.0.1:8000`.
     - Lançamento de dados e verificação da integridade.
     - Execução do backup e desligamento pelo `parar.bat`.
  - Caso o Windows Sandbox não possa ser executado no ambiente de terminal restrito, declarar explicitamente no relatório final o que foi comprovado por teste sintético e o que necessita de validação final no Sandbox do usuário.

---

### Requisito 11: Cópia para Destino Secundário em Processo Isolado com SHA-256
- **Não executar cópia síncrona com `copy()` dentro do processo HTTP**:
  - Disparar a cópia como um subprocesso isolado com tempo limite estrito (timeout de 120s), usando `Process::timeout(120)->run(...)`.
  - Se o processo estourar o tempo limite, o processo é encerrado à força (`kill`).
- **Verificação Dupla de Integridade no Destino**:
  1. **Conferência de Tamanho**: `filesize($destino) === filesize($origem)`.
  2. **Conferência Criptográfica**: `hash_file('sha256', $destino) === hash_file('sha256', $origem)`.
  - Se o hash ou tamanho divergirem, o arquivo corrompido é imediatamente apagado do destino secundário e a operação é marcada como falha com mensagem descritiva.
- Atualizar todos os testes automatizados correspondentes em `tests/Feature/BackupRunnerTest.php`.

---

## 3. Sequência de Commits Planejada (Após Aprovação)

Cada item será implementado e comitado isoladamente seguindo a regra de testes (`php artisan test --compact`) e build (`npm run build`) verdes antes de cada commit:

1. `feat(backup): copy to extra destination in isolated process with sha256 verification` (Requisito 11)
2. `feat(runtime): add portable runtime packaging script with sha256 verification` (Requisito 1 e 9)
3. `feat(ops): implement portable mysql scripts, first-run initialization and graceful shutdown` (Requisitos 2, 3, 4, 5, 6, 7)
4. `test(ops): add automated tests for portable runtime initialization and crash recovery` (Requisitos 5 e 8)
5. `docs: add portable package documentation, licenses and sandbox acceptance guide` (Requisitos 9 e 10)
