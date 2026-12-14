# WhatsApp Templates — RSMotors

> **⚠️ NUNCA usar `Body` em mensagens iniciadas pelo negócio (Business-Initiated).**  
> Fora da janela de 24h o Twilio rejeita texto livre com erro 63016.  
> Sempre usar `ContentSid` + `ContentVariables` com um template aprovado.  
>
> **Deploy sempre manual pelo Dashboard do Supabase** — nunca via CI/CD automático.

---

## Templates em uso

| Edge Function | Nome do template (Twilio) | ContentSid | Variáveis |
|---|---|---|---|
| `whatsapp-recordatorio` | Recordatorio de cita RSMotors | `HXeb5915647f38be6a4f09a72d91097bc7` | `1`=nombre · `2`=matrícula · `3`=servicio · `4`=hora |
| `whatsapp-confirmacion` | Confirmación de cita RSMotors | `HXe1f94f48ec226628ae40e09c3e3ab7d2` | `1`=nombre · `2`=matrícula · `3`=servicio · `4`=fecha (es-ES) · `5`=hora HH:MM |
| `whatsapp-listo` | Vehículo listo RSMotors | `HX5834aeaedb6a5a6606738a9f18e6807a` | `1`=nombre · `2`=matrícula/vehículo |

---

## Notas por função

### `whatsapp-recordatorio`

- **Trigger:** chamada direta (cron / scheduler), **não** usa Database Webhook.
- **Input esperado no body:** `{ telefono, nombre, matricula?, servicio?, hora }`
- `matricula` e `servicio` podem ser `null`/`undefined` — são enviados como `''`.

### `whatsapp-confirmacion`

- **Trigger:** Database Webhook em **INSERT** na tabela `citas`.
- Envia template ao cliente + notificação em **texto livre** ao número interno `665058633`.  
  A notificação interna funciona porque a equipa está em conversa ativa (Business-Initiated dentro da janela 24h).

### `whatsapp-listo`

- **Trigger:** Database Webhook em **UPDATE** na tabela `citas` quando `estado` muda para `'listo'`.
- Ignora se `old_record.estado` já era `'listo'` (idempotência).

---

## Gestão de templates

Os templates são aprovados e geridos em:  
**Twilio Console → Messaging → Content Template Builder**

Para criar/editar um template: submeter para aprovação Meta (WhatsApp) antes de usar em produção.
