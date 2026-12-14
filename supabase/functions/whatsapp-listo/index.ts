import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

const TWILIO_ACCOUNT_SID = Deno.env.get('TWILIO_ACCOUNT_SID')!;
const TWILIO_AUTH_TOKEN  = Deno.env.get('TWILIO_AUTH_TOKEN')!;
const TWILIO_FROM        = Deno.env.get('TWILIO_WHATSAPP_FROM')!;
const twilioUrl          = `https://api.twilio.com/2010-04-01/Accounts/${TWILIO_ACCOUNT_SID}/Messages.json`;
const auth               = btoa(`${TWILIO_ACCOUNT_SID}:${TWILIO_AUTH_TOKEN}`);

// Template: "Vehículo listo RSMotors" (vars: 1=nombre, 2=matrícula/vehículo)
const TEMPLATE_LISTO = 'HX5834aeaedb6a5a6606738a9f18e6807a';

function normalizePhone(tel: string): string {
  const clean = String(tel).replace(/\D/g, '');
  return clean.startsWith('34') ? clean : `34${clean}`;
}

// Disparada por Database Webhook em UPDATE na tabela citas quando estado → 'listo'.
serve(async (req) => {
  try {
    const payload    = await req.json();
    const record     = payload.record;
    const old_record = payload.old_record;

    if (record?.estado !== 'listo' || old_record?.estado === 'listo') {
      return new Response(JSON.stringify({ skipped: true }), { status: 200 });
    }

    const supabase = createClient(
      Deno.env.get('SUPABASE_URL')!,
      Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,
    );

    const { data: cita } = await supabase
      .from('citas')
      .select('*, clientes(*), vehiculos(*)')
      .eq('id', record.id)
      .single();

    if (!cita) {
      return new Response(JSON.stringify({ error: 'Cita não encontrada' }), { status: 404 });
    }

    const cliente  = cita.clientes;
    const matricula = cita.vehiculos?.matricula ?? 'tu vehículo';

    const resp = await fetch(twilioUrl, {
      method: 'POST',
      headers: {
        Authorization: `Basic ${auth}`,
        'Content-Type': 'application/x-www-form-urlencoded',
      },
      body: new URLSearchParams({
        From:             TWILIO_FROM,
        To:               `whatsapp:+${normalizePhone(cliente.telefono)}`,
        ContentSid:       TEMPLATE_LISTO,
        ContentVariables: JSON.stringify({
          '1': cliente.nombre,
          '2': matricula,
        }),
      }).toString(),
    });

    const result = await resp.json();
    console.log('Twilio response:', JSON.stringify(result));

    return new Response(JSON.stringify({ ok: true }), { status: 200 });

  } catch (err) {
    console.error('Erro:', String(err));
    return new Response(JSON.stringify({ error: String(err) }), { status: 500 });
  }
});
