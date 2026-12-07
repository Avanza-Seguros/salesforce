/**
 * @creation date: 07/12/2026
 * @author: Sergio Uribe Toledo - Volestra
 * @description: Envía una plantilla a un listado de correos en segundo plano (por ejemplo, el derecho de conversión de
 *               Luxoft a los titulares de la póliza). Cada lote se envía con EnvioCorreoPlantilla en su propia transacción
 *               (máximo 10 correos por lote: límite de envíos por transacción), un correo por dirección y sin repetir
 *               direcciones. Al terminar deja una tarea con el resumen en el registro indicado y le avisa por correo a quien
 *               lo lanzó, como el envío de correos desde Asegurados (EnvioCorreosAseguradosBatch).
 */
public with sharing class EnvioPlantillaListaBatch implements Database.Batchable<String>, Database.Stateful {

	// Correos por lote: Salesforce permite 10 envíos por transacción y EnvioCorreoPlantilla hace uno por correo.
	public static final Integer LOTE = 10;

	private Id registroId;
	private String plantilla;
	private String campana;
	private String remitente;
	private List<String> correos;
	private String nota;

	// Resumen de todos los lotes.
	@TestVisible private List<String> enviadosA = new List<String>();
	@TestVisible private List<String> errores = new List<String>();

	/**
	 * @creation date: 07/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Prepara el envío.
	 * @param registroId: registro donde queda la tarea con el resumen (cuenta, póliza u oportunidad; opcional).
	 * @param plantilla: nombre API de la plantilla.
	 * @param campana: Campaña de respuesta (manda la versión general de la plantilla; opcional).
	 * @param remitente: dirección de toda la organización desde la que se envía (opcional).
	 * @param correos: destinatarios; las direcciones vacías o repetidas se quitan.
	 * @param nota: texto que se agrega al resumen (por ejemplo, quiénes no tenían correo en el listado; opcional).
	 */
	public EnvioPlantillaListaBatch(Id registroId, String plantilla, String campana, String remitente, List<String> correos, String nota) {
		this.registroId = registroId;
		this.plantilla = plantilla;
		this.campana = campana;
		this.remitente = remitente;
		this.nota = nota;
		this.correos = new List<String>();
		Set<String> vistos = new Set<String>();
		for (String c : correos == null ? new List<String>() : correos) {
			if (String.isBlank(c) || !vistos.add(c.trim().toLowerCase())) { continue; }
			this.correos.add(c.trim());
		}
	}

	public Iterable<String> start(Database.BatchableContext bc) {
		return correos;
	}

	public void execute(Database.BatchableContext bc, List<String> lote) {
		List<EnvioCorreoPlantilla.Solicitud> sols = new List<EnvioCorreoPlantilla.Solicitud>();
		for (String c : lote) {
			EnvioCorreoPlantilla.Solicitud s = new EnvioCorreoPlantilla.Solicitud();
			s.plantilla = plantilla;
			s.campana = campana;
			s.remitente = remitente;
			s.correo = c;
			sols.add(s);
		}
		try {
			List<EnvioCorreoPlantilla.Resultado> rs = EnvioCorreoPlantilla.enviar(sols);
			for (Integer i = 0; i < rs.size(); i++) {
				if (rs[i].enviado == true) { enviadosA.add(lote[i]); }
				else { errores.add(lote[i] + ': ' + rs[i].mensaje); }
			}
		} catch (Exception e) {
			for (String c : lote) { errores.add(c + ': ' + e.getMessage()); }
		}
	}

	public void finish(Database.BatchableContext bc) {
		String asunto = ('Envío de correos · ' + plantilla + ': ' + enviadosA.size() + ' enviados'
			+ (errores.isEmpty() ? '' : ', ' + errores.size() + ' sin enviar')).left(255);
		String detalle = String.join(resumen(), '\n');
		Task t = new Task(Status = 'Completed', ActivityDate = Date.today(), Priority = 'Normal', OwnerId = UserInfo.getUserId(),
			Subject = asunto, Description = detalle.left(32000));
		if (registroId != null) { t.WhatId = registroId; }
		Database.insert(t, false);
		// Aviso a quien lanzó el envío (a un usuario: no cuenta en el límite diario de correos).
		try {
			Messaging.SingleEmailMessage m = new Messaging.SingleEmailMessage();
			m.setTargetObjectId(UserInfo.getUserId());
			m.setSaveAsActivity(false);
			m.setSubject(asunto);
			m.setPlainTextBody(detalle.left(30000));
			Messaging.sendEmail(new List<Messaging.SingleEmailMessage>{ m }, false);
		} catch (Exception e) {
			System.debug(LoggingLevel.WARN, 'No se envió el aviso del envío de correos: ' + e.getMessage());
		}
	}

	// Líneas del resumen: totales, los que no se enviaron (con el motivo), la nota y a quiénes se envió.
	@TestVisible
	private List<String> resumen() {
		List<String> lineas = new List<String>{ 'Plantilla: ' + plantilla + (String.isBlank(campana) ? '' : ' (versión general, liga de ' + campana + ')'),
			'Correos en el envío: ' + correos.size(), 'Enviados: ' + enviadosA.size(), 'Sin enviar: ' + errores.size() };
		if (!errores.isEmpty()) {
			lineas.add('');
			lineas.add('Detalle de los que no se enviaron:');
			lineas.addAll(errores);
		}
		if (String.isNotBlank(nota)) {
			lineas.add('');
			lineas.add(nota);
		}
		if (!enviadosA.isEmpty()) {
			lineas.add('');
			lineas.add('Enviados a:');
			lineas.addAll(enviadosA);
		}
		return lineas;
	}
}
