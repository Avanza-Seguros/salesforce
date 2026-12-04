/**
 *   @name: EnvioPlantillaClienteBatch
 *   @version: 1.0
 *   @creation date: 04/12/2026
 *   @author: Sergio Uribe Toledo - Volestra
 *   @description: Envía una plantilla de correo a los titulares vigentes (con contacto y correo) de las pólizas vigentes
 *                 de un cliente: la cuenta con ese Id o nombre y sus filiales (las cuentas cuya cuenta padre es esa).
 *                 Lo lanza EnvioPlantillaCliente.
 *                 - Una dirección recibe un solo correo aunque sea titular en varias pólizas.
 *                 - No se envía a correos genéricos (xxx@..., @correo.com).
 *                 - Los marcadores {{...}} de la plantilla se llenan con el titular y su póliza (ver PlantillaCorreo):
 *                   NOMBRE, NOMBRE_ASEGURADO, POLIZA, CONTRATANTE y CERTIFICADO.
 *                 - Si la plantilla tiene botones de respuesta ({{LINK_RESPUESTA_CONTRATAR}}, {{LINK_RESPUESTA_CANCELAR}}),
 *                   cada correo lleva su propia liga y se crea su Respuesta_Correo__c (ver RespuestaCorreoController).
 *                   Si el correo no sale, su respuesta se borra.
 *                 - Al terminar deja una tarea completada en la cuenta del cliente con cuántos se enviaron y los que no.
 *                 Si se acaba el límite diario de correos, los que faltan quedan en la tarea como no enviados.
 *                 Si se indican correos de aviso, al terminar les manda el resumen con la lista de cada titular (CSV).
 *                 Sin sharing: un flujo programado lo lanza con el usuario de procesos automáticos.
 */
public without sharing class EnvioPlantillaClienteBatch implements Database.Batchable<SObject>, Database.Stateful {

	// Titulares por lote: se envían en una sola llamada a Messaging.sendEmail.
	public static final Integer LOTE = 50;
	static final Pattern GENERICO = Pattern.compile('(?i)^x+@.*|.*@correo\\.com$');

	private String plantilla;
	private String cliente;
	private String ramo;
	private String remitente;

	@TestVisible private Integer enviados = 0;
	@TestVisible private List<String> errores = new List<String>();
	@TestVisible private Integer omitidos = 0;
	private Set<String> direcciones = new Set<String>();
	private Boolean conRespuesta = false;
	// Resumen: enviados por póliza y un renglón por titular (póliza, certificado, nombre, correo y resultado).
	private Map<String, Integer> porPoliza = new Map<String, Integer>();
	@TestVisible private List<String> renglones = new List<String>();
	private List<String> avisoPara = new List<String>();
	private List<String> avisoCopia = new List<String>();

	public EnvioPlantillaClienteBatch(String plantilla, String cliente, String ramo, String remitente) {
		this.plantilla = plantilla;
		this.cliente = cliente;
		this.ramo = ramo;
		this.remitente = remitente;
	}

	/**
	 * @creation date: 04/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: A quién se manda el resumen al terminar (correos separados por coma; máximo 5 en cada uno).
	 * @param para: destinatarios del resumen.
	 * @param copia: copias del resumen (opcional).
	 * @return el mismo proceso.
	 */
	public EnvioPlantillaClienteBatch conAviso(String para, String copia) {
		avisoPara = RenovacionGmmContributoria.correos(para);
		avisoCopia = RenovacionGmmContributoria.correos(copia);
		return this;
	}

	public Database.QueryLocator start(Database.BatchableContext bc) {
		String c = cliente;
		Id cuentaId = idCuenta(cliente);
		String r = ramo;
		Datetime ahora = Datetime.now();
		return Database.getQueryLocator(
			'SELECT Id, ParticipantName, ParticipantCode, PrimaryParticipantContactId, PrimaryParticipantContact.FirstName,'
			+ ' PrimaryParticipantContact.Name, PrimaryParticipantContact.Email, InsurancePolicyId, InsurancePolicy.Name,'
			+ ' InsurancePolicy.NameInsured.Name, InsurancePolicy.NameInsuredId'
			+ ' FROM InsurancePolicyParticipant'
			+ ' WHERE IsActiveParticipant = true AND RelatedInsPolicyParticipantId = null AND PrimaryParticipantContactId != null'
			+ ' AND PrimaryParticipantContact.Email != null'
			+ (cuentaId != null ? ' AND (InsurancePolicy.NameInsuredId = :cuentaId OR InsurancePolicy.NameInsured.ParentId = :cuentaId)'
				: ' AND (InsurancePolicy.NameInsured.Name = :c OR InsurancePolicy.NameInsured.Parent.Name = :c)')
			+ ' AND (InsurancePolicy.ExpirationDate = null OR InsurancePolicy.ExpirationDate >= :ahora)'
			+ (r == null ? '' : ' AND InsurancePolicy.Ramo__c = :r')
			+ ' ORDER BY InsurancePolicy.Name, ParticipantCode');
	}

	public void execute(Database.BatchableContext bc, List<InsurancePolicyParticipant> titulares) {
		List<EmailTemplate> tpls = [SELECT Id, Subject, HtmlValue, Body FROM EmailTemplate WHERE DeveloperName = :plantilla LIMIT 1];
		if (tpls.isEmpty()) {
			errores.add('No existe la plantilla ' + plantilla + '.');
			return;
		}
		EmailTemplate t = tpls[0];
		Boolean conCampos = contiene(t.Subject, '{!') || contiene(t.HtmlValue, '{!') || contiene(t.Body, '{!');
		Map<String, String> opciones = RespuestaCorreoController.opciones(new List<String>{ t.HtmlValue, t.Body });
		String base = opciones.isEmpty() ? null : RespuestaCorreoController.ligaBase();
		if (!opciones.isEmpty()) { conRespuesta = true; }
		Id owe = null;
		if (String.isNotBlank(remitente)) {
			for (OrgWideEmailAddress o : [SELECT Id FROM OrgWideEmailAddress WHERE Address = :remitente LIMIT 1]) { owe = o.Id; }
		}
		List<Messaging.SingleEmailMessage> mensajes = new List<Messaging.SingleEmailMessage>();
		List<InsurancePolicyParticipant> destinos = new List<InsurancePolicyParticipant>();
		List<Respuesta_Correo__c> respuestas = new List<Respuesta_Correo__c>();
		for (InsurancePolicyParticipant p : titulares) {
			String correo = p.PrimaryParticipantContact.Email.trim();
			Boolean generico = GENERICO.matcher(correo).matches();
			if (generico || direcciones.contains(correo.toLowerCase())) {
				omitidos++;
				renglon(p, correo, generico ? 'Omitido: correo genérico' : 'Omitido: dirección repetida');
				continue;
			}
			direcciones.add(correo.toLowerCase());
			Respuesta_Correo__c r = opciones.isEmpty() ? null : respuesta(p, correo);
			Messaging.SingleEmailMessage m;
			try {
				m = mensaje(t, conCampos, p, r == null ? null : RespuestaCorreoController.ligas(base, r.Token__c, opciones));
			} catch (Exception e) {
				errores.add(p.ParticipantName + ': no se pudo armar el correo (' + e.getMessage() + ').');
				renglon(p, correo, 'No enviado: ' + e.getMessage());
				continue;
			}
			m.setToAddresses(new List<String>{ correo });
			m.setSaveAsActivity(false);
			if (owe != null) { m.setOrgWideEmailAddressId(owe); }
			mensajes.add(m);
			destinos.add(p);
			respuestas.add(r);
		}
		if (mensajes.isEmpty()) { return; }
		if (!opciones.isEmpty()) {
			// Sin su respuesta guardada, la liga no serviría: ese correo no se envía.
			List<Database.SaveResult> guardadas = Database.insert(respuestas, false);
			for (Integer i = guardadas.size() - 1; i >= 0; i--) {
				if (guardadas[i].isSuccess()) { continue; }
				String motivo = 'no se pudo guardar su liga de respuesta (' + guardadas[i].getErrors()[0].getMessage() + ')';
				errores.add(destinos[i].ParticipantName + ': ' + motivo + '.');
				renglon(destinos[i], mensajes[i].getToAddresses()[0], 'No enviado: ' + motivo);
				mensajes.remove(i);
				destinos.remove(i);
				respuestas.remove(i);
			}
			if (mensajes.isEmpty()) { return; }
		}
		List<Messaging.SendEmailResult> res;
		try {
			res = Messaging.sendEmail(mensajes, false);
		} catch (Exception e) {
			errores.add(mensajes.size() + ' titulares de un lote no se enviaron: ' + e.getMessage());
			for (Integer i = 0; i < destinos.size(); i++) { renglon(destinos[i], mensajes[i].getToAddresses()[0], 'No enviado: ' + e.getMessage()); }
			if (!opciones.isEmpty()) { Database.delete(respuestas, false); }
			return;
		}
		List<Respuesta_Correo__c> sinEnviar = new List<Respuesta_Correo__c>();
		for (Integer i = 0; i < res.size(); i++) {
			InsurancePolicyParticipant p = destinos[i];
			if (res[i].isSuccess()) {
				enviados++;
				String pol = p.InsurancePolicy.Name;
				porPoliza.put(pol, (porPoliza.containsKey(pol) ? porPoliza.get(pol) : 0) + 1);
				renglon(p, mensajes[i].getToAddresses()[0], 'Enviado');
			} else {
				errores.add(p.ParticipantName + ': ' + res[i].getErrors()[0].getMessage());
				renglon(p, mensajes[i].getToAddresses()[0], 'No enviado: ' + res[i].getErrors()[0].getMessage());
				if (respuestas[i] != null) { sinEnviar.add(respuestas[i]); }
			}
		}
		if (!sinEnviar.isEmpty()) { Database.delete(sinEnviar, false); }
	}

	// Respuesta (todavía sin contestar) del correo de un titular, con el código de su liga.
	private Respuesta_Correo__c respuesta(InsurancePolicyParticipant p, String correo) {
		return new Respuesta_Correo__c(Token__c = RespuestaCorreoController.nuevoCodigo(), Contacto__c = p.PrimaryParticipantContactId,
			Poliza__c = p.InsurancePolicyId, Cuenta__c = p.InsurancePolicy.NameInsuredId, Correo__c = correo, Plantilla__c = plantilla,
			Certificado__c = CensoColectivoController.certificadoLimpio(p.ParticipantCode), Fecha_Envio__c = Datetime.now());
	}

	public void finish(Database.BatchableContext bc) {
		Id cuentaId = idCuenta(cliente);
		List<Account> cuentas = cuentaId != null ? [SELECT Id, Name FROM Account WHERE Id = :cuentaId LIMIT 1]
			: [SELECT Id, Name FROM Account WHERE Name = :cliente ORDER BY CreatedDate LIMIT 1];
		List<String> lineas = new List<String>{
			'Plantilla: ' + plantilla, 'Cliente: ' + (cuentas.isEmpty() ? cliente : cuentas[0].Name) + (ramo == null ? '' : ' · ramo ' + ramo),
			'Enviados: ' + enviados, 'Omitidos (correo repetido o genérico): ' + omitidos, 'No enviados: ' + errores.size() };
		if (conRespuesta) { lineas.add('Las respuestas de los asegurados quedan en la pestaña Respuestas a correos (plantilla ' + plantilla + ').'); }
		if (!porPoliza.isEmpty()) {
			List<String> pols = new List<String>(porPoliza.keySet());
			pols.sort();
			lineas.add('');
			lineas.add('Enviados por póliza:');
			for (String pol : pols) { lineas.add('- ' + pol + ': ' + porPoliza.get(pol)); }
		}
		if (!errores.isEmpty()) {
			lineas.add('');
			lineas.add('Detalle de los que no se enviaron:');
			lineas.addAll(errores);
		}
		Database.insert(new Task(WhatId = cuentas.isEmpty() ? null : cuentas[0].Id, Status = 'Completed', ActivityDate = Date.today(),
			Priority = 'Normal', Subject = ('Envío de correos · ' + plantilla + ': ' + enviados + ' enviados'
				+ (errores.isEmpty() ? '' : ', ' + errores.size() + ' sin enviar')).left(255),
			Description = String.join(lineas, '\n').left(32000)), false);
		avisar(lineas);
	}

	// Resumen por correo a quien se indicó, con la lista de cada titular en CSV (no falla el proceso si no sale).
	private void avisar(List<String> lineas) {
		if (avisoPara.isEmpty()) { return; }
		try {
			Messaging.SingleEmailMessage m = new Messaging.SingleEmailMessage();
			m.setToAddresses(avisoPara);
			if (!avisoCopia.isEmpty()) { m.setCcAddresses(avisoCopia); }
			m.setSubject(('Resumen del envío · ' + plantilla + ': ' + enviados + ' enviados'
				+ (errores.isEmpty() ? '' : ', ' + errores.size() + ' sin enviar')).left(255));
			m.setPlainTextBody('Terminó el envío de correos.\n\n' + String.join(lineas, '\n').left(30000)
				+ '\n\nEn el archivo adjunto va cada titular con su resultado.');
			m.setSaveAsActivity(false);
			if (String.isNotBlank(remitente)) {
				for (OrgWideEmailAddress o : [SELECT Id FROM OrgWideEmailAddress WHERE Address = :remitente LIMIT 1]) { m.setOrgWideEmailAddressId(o.Id); }
			}
			Messaging.EmailFileAttachment a = new Messaging.EmailFileAttachment();
			a.setFileName('Resumen envío ' + plantilla + '.csv');
			a.setContentType('text/csv; charset=UTF-8');
			// Con BOM para que Excel lea los acentos.
			a.setBody(Blob.valueOf('\uFEFF' + 'Póliza,Certificado,Titular,Correo,Resultado\n' + String.join(renglones, '\n')));
			m.setFileAttachments(new List<Messaging.EmailFileAttachment>{ a });
			Messaging.sendEmail(new List<Messaging.SingleEmailMessage>{ m }, false);
		} catch (Exception e) {
			System.debug(LoggingLevel.WARN, 'No se envió el resumen del envío: ' + e.getMessage());
		}
	}

	private void renglon(InsurancePolicyParticipant p, String correo, String resultado) {
		renglones.add(String.join(new List<String>{ csv(p.InsurancePolicy.Name), csv(CensoColectivoController.certificadoLimpio(p.ParticipantCode)),
			csv(p.ParticipantName), csv(correo), csv(resultado) }, ','));
	}

	private static String csv(String v) {
		String t = v == null ? '' : v;
		return t.containsAny(',"\n') ? '"' + t.replace('"', '""') + '"' : t;
	}

	// Correo de un titular: la plantilla (con sus campos de Salesforce, si los tiene) y los marcadores {{...}} llenos.
	@TestVisible
	private static Messaging.SingleEmailMessage mensaje(EmailTemplate t, Boolean conCampos, InsurancePolicyParticipant p) {
		return mensaje(t, conCampos, p, null);
	}

	// extra: más marcadores, como las ligas de respuesta.
	@TestVisible
	private static Messaging.SingleEmailMessage mensaje(EmailTemplate t, Boolean conCampos, InsurancePolicyParticipant p,
			Map<String, String> extra) {
		String asunto = t.Subject;
		String html = t.HtmlValue;
		String texto = t.Body;
		if (conCampos) {
			Messaging.SingleEmailMessage r;
			try {
				r = Messaging.renderStoredEmailTemplate(t.Id, p.PrimaryParticipantContactId, p.InsurancePolicyId);
			} catch (Exception e) {
				r = Messaging.renderStoredEmailTemplate(t.Id, p.PrimaryParticipantContactId, null);
			}
			asunto = r.getSubject();
			html = r.getHtmlBody();
			texto = r.getPlainTextBody();
		}
		String completo = String.isNotBlank(p.PrimaryParticipantContact.Name) ? p.PrimaryParticipantContact.Name : p.ParticipantName;
		String pila = String.isNotBlank(p.PrimaryParticipantContact.FirstName) ? p.PrimaryParticipantContact.FirstName
			: RenovacionGmmContributoria.primerNombre(completo);
		Map<String, String> v = new Map<String, String>{
			'NOMBRE' => RenovacionGmmContributoria.nombreVisible(pila),
			'NOMBRE_ASEGURADO' => RenovacionGmmContributoria.nombreVisible(completo),
			'POLIZA' => p.InsurancePolicy.Name,
			'CONTRATANTE' => p.InsurancePolicy.NameInsured == null ? '' : p.InsurancePolicy.NameInsured.Name,
			'CERTIFICADO' => CensoColectivoController.certificadoLimpio(p.ParticipantCode)
		};
		if (extra != null) { v.putAll(extra); }
		Messaging.SingleEmailMessage m = new Messaging.SingleEmailMessage();
		m.setSubject(PlantillaCorreo.llenar(asunto, v, null, false));
		if (html != null) { m.setHtmlBody(PlantillaCorreo.llenar(html, v, null, true)); }
		if (texto != null) { m.setPlainTextBody(PlantillaCorreo.llenar(texto, v, null, false)); }
		return m;
	}

	private static Boolean contiene(String s, String x) { return s != null && s.contains(x); }

	// El cliente puede venir como Id de la cuenta (001...): así no depende de cómo se escriba el nombre.
	@TestVisible
	private static Id idCuenta(String cliente) {
		if (String.isBlank(cliente) || !Pattern.matches('001[A-Za-z0-9]{12}([A-Za-z0-9]{3})?', cliente.trim())) { return null; }
		try { return Id.valueOf(cliente.trim()); } catch (Exception e) { return null; }
	}
}
