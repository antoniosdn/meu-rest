# Meu REST

Cliente REST nativo para Mac, leve e em português, feito em SwiftUI e sem dependências externas.

## O que faz

- GET, POST, PUT, PATCH, DELETE, HEAD e OPTIONS, com parâmetros, headers e body JSON, texto ou formulário
- Requisições salvas em coleções, com gravação automática, e histórico dos últimos 50 envios
- Ambientes com URL base, login e variáveis: `{{baseUrl}}`, `{{usuario}}`, `{{senha}}` e as que você criar
- Autenticação Basic, Bearer e **Token do Protheus**, que pede, guarda e renova o token sozinho
- Cola um cURL e preenche a requisição; copia a requisição como cURL, com ou sem credenciais
- Resposta com JSON formatado e colorido, busca, headers, tempo e tamanho
- Acentos corretos mesmo quando o Protheus responde em Windows-1252 ou mistura as codificações

## Atalhos

| Atalho | Ação |
|---|---|
| ⌘↩ / ⌘. | Enviar / cancelar |
| ⌘N / ⇧⌘N | Nova requisição / nova coleção |
| ⇧⌘V / ⇧⌘C | Colar cURL / copiar como cURL |
| ⌘1 a ⌘9 | Trocar de ambiente |
| ⌥⌘E | Editar ambientes |
| ⌘F | Buscar na resposta ou no body (clique no texto antes) |

## Instalar

Requer macOS 14 ou superior e as ferramentas de linha de comando da Apple (`xcode-select --install`). Não precisa do Xcode.

```bash
./scripts/gerar-app.sh
```

O app fica em `dist/Meu REST.app`; arraste-o para Aplicativos. A assinatura é local, então ele serve para o Mac em que foi gerado.

## Token do Protheus

No ambiente, preencha a URL base (normalmente termina em `/rest`), o usuário e a senha. Na requisição, escolha Autenticação › Token do Protheus.

O app chama `POST {{baseUrl}}/api/oauth2/v1/token` com usuário e senha nos headers, para não aparecerem em log de URL. Antes de vencer, renova com o `refresh_token`; se a renovação falhar, faz login de novo. Se um token guardado for recusado (401), pede outro e repete a chamada uma vez. O token fica só na memória e só é enviado ao servidor do próprio ambiente.

## Segurança

- Senhas, tokens, variáveis secretas e headers de credencial (`Authorization`, `Cookie`, `password`, `X-Api-Key` e similares) ficam no Keychain. O arquivo `~/Library/Application Support/Meu REST/dados.json` não os guarda. Credencial escrita na URL, nos parâmetros ou no body vai para o arquivo; use uma variável secreta.
- Certificado inválido só é aceito no ambiente em que você liberar.
- Redirecionamento para outro servidor não leva os headers de credencial.
- Depois de gerar uma versão nova, o macOS pede autorização para ler as senhas já salvas, porque a assinatura local muda.

## Limitações

- Não envia body em GET (restrição do macOS).
- Não envia arquivo (multipart) nem importa coleção do Postman.
- Cookies não passam de uma requisição para outra; use o header `Cookie`.

## Desenvolvimento

O núcleo está em `Sources/RESTCore` e as telas em `Sources/RESTMac`.

```bash
./scripts/testar.sh
```

Os testes sobem um servidor temporário em 127.0.0.1. Para abrir o app com dados separados: `open --env MEUREST_DIR=/caminho "dist/Meu REST.app"`.

## Licença

[MIT](LICENSE)
