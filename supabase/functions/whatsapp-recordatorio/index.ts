import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';

const TWILIO_ACCOUNT_SID = Deno.env.get('TWILIO_ACCOUNT_SID')!;
const TWILIO_AUTH_TOKEN  = Deno.env.get('TWILIO_AUTH_TOKEN')!;
const TWILIO_FROM        = Deno.env.get('TWILIO_WHATSAPP_FROM')!;
const twilioUrl          = `https://api.twilio.com/2010-04-01/Accounts/${TWILIO_ACCOUNT_SID}/Messages.json`;
const auth               = btoa(`${TWILIO_ACCOUNT_SID}:${TWILIO_AUTH_TOKEN}`);

// Template: "Recordatorio de cita RSMotors" (vars: 1=nombre, 2=matrícula, 3=servicio, 4=hora)
const TEMPLATE_RECORDATORIO = 'HXeb5915647f38be6a4f09a72d91097bc7';

function normalizePhone(tel: string): string {
  const clean = String(tel).replace(/\D/g, '');
  return clean.startsWith('34') ? clean : `34${clean}`;
}

// Recebe { telefono, nombre, matricula?, servicio?, hora } no body.
// Chamada pelo cron/scheduler da agenda — NÃO usa Database Webhook.
serve(async (req) => {
  try {
    const body = await req.json();
    console.log('Body recebido:', JSON.stringify(body));

    const { telefono, nombre, matricula, servicio, hora } = body;
    if (!telefono || !nombre || !hora) {
      return new Response(
        JSON.stringify({ error: 'Faltam campos obrigatórios: telefono, nombre, hora' }),
        { status: 400, headers: { 'Content-Type': 'application/json' } },
      );
    }

    const resp = await fetch(twilioUrl, {
      method: 'POST',
      headers: {
        Authorization: `Basic ${auth}`,
        'Content-Type': 'application/x-www-form-urlencoded',
      },
      body: new URLSearchParams({
        From:             TWILIO_FROM,
        To:               `whatsapp:+${normalizePhone(telefono)}`,
        ContentSid:       TEMPLATE_RECORDATORIO,
        ContentVariables: JSON.stringify({
          '1': nombre,
          '2': matricula ?? '',
          '3': servicio ?? '',
          '4': hora,
        }),
      }).toString(),
    });

    const result = await resp.json();
    console.log('Twilio response:', JSON.stringify(result));

    if (!resp.ok) {
      return new Response(
        JSON.stringify({ error: result }),
        { status: 500, headers: { 'Content-Type': 'application/json' } },
      );
    }

    return new Response(
      JSON.stringify({ sid: result.sid }),
      { status: 200, headers: { 'Content-Type': 'application/json' } },
    );
  } catch (err) {
    console.error('Erro inesperado:', err);
    return new Response(
      JSON.stringify({ error: String(err) }),
      { status: 500, headers: { 'Content-Type': 'application/json' } },
    );
  }
});
