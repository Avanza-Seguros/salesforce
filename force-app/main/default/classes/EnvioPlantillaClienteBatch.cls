/**
 *   @name: EnvioPlantillaClienteBatch
 *   @version: 1.0
 *   @creation date: 04/12/2026
 *   @author: Sergio Uribe Toledo - Volestra
 *   @description: Envía una plantilla de correo a los titulares vigentes (con contacto y correo) de las pólizas vigentes
 *                 de un cliente: la cuenta con ese nombre o cuya cuenta padre se llama así. Lo lanza EnvioPlantillaCliente.
 *                 - Una dirección recibe un solo correo aunque sea titular en varias pólizas.
 *                 - No se envía a correos genéricos (xxx@..., @correo.com).
 *                 - Los marcadores {{...}} de la plantilla se llenan con el titular y su póliza (ver PlantillaCorreo):
 *                   NOMBRE, NOMBRE_ASEGURADO, POLIZA, CONTRATANTE y CERTIFICADO.
 *                 - Al terminar deja una tarea completada en la cuenta del cliente con cuántos se enviaron y los que no.
 *                 Si se acaba el límite diario de correos, los que faltan quedan en la tarea como no enviados.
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

	public EnvioPlantillaClienteBatch(String plantilla, String cliente, String ramo, String remitente) {
		this.plantilla = plantilla;
		this.cliente = cliente;
		this.ramo = ramo;
		this.remitente = remitente;
	}

	public Database.QueryLocator start(Database.BatchableContext bc) {
		String c = cliente;
		String r = ramo;
		Datetime ahora = Datetime.now();
		return Database.getQueryLocator(
			'SELECT Id, ParticipantName, ParticipantCode, PrimaryParticipantContactId, PrimaryParticipantContact.FirstName,'
			+ ' PrimaryParticipantContact.Name, PrimaryParticipantContact.Email, InsurancePolicyId, InsurancePolicy.Name,'
			+ ' InsurancePolicy.NameInsured.Name'
			+ ' FROM InsurancePolicyParticipant'
			+ ' WHERE IsActiveParticipant = true AND RelatedInsPolicyParticipantId = null AND PrimaryParticipantContactId != null'
			+ ' AND PrimaryParticipantContact.Email != null'
			+ ' AND (InsurancePolicy.NameInsured.Name = :c OR InsurancePolicy.NameInsured.Parent.Name = :c)'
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
		Id owe = null;
		if (String.isNotBlank(remitente)) {
			for (OrgWideEmailAddress o : [SELECT Id FROM OrgWideEmailAddress WHERE Address = :remitente LIMIT 1]) { owe = o.Id; }
		}
		List<Messaging.SingleEmailMessage> mensajes = new List<Messaging.SingleEmailMessage>();
		List<InsurancePolicyParticipant> destinos = new List<InsurancePolicyParticipant>();
		for (InsurancePolicyParticipant p : titulares) {
			String correo = p.PrimaryParticipantContact.Email.trim();
			if (GENERICO.matcher(correo).matches() || direcciones.contains(correo.toLowerCase())) { omitidos++; continue; }
			direcciones.add(correo.toLowerCase());
			Messaging.SingleEmailMessage m;
			try {
				m = mensaje(t, conCampos, p);
			} catch (Exception e) {
				errores.add(p.ParticipantName + ': no se pudo armar el correo (' + e.getMessage() + ').');
				continue;
			}
			m.setToAddresses(new List<String>{ correo });
			m.setSaveAsActivity(false);
			if (owe != null) { m.setOrgWideEmailAddressId(owe); }
			mensajes.add(m);
			destinos.add(p);
		}
		if (mensajes.isEmpty()) { return; }
		List<Messaging.SendEmailResult> res;
		try {
			res = Messaging.sendEmail(mensajes, false);
		} catch (Exception e) {
			errores.add(mensajes.size() + ' titulares de un lote no se enviaron: ' + e.getMessage());
			return;
		}
		for (Integer i = 0; i < res.size(); i++) {
			if (res[i].isSuccess()) { enviados++; }
			else { errores.add(destinos[i].ParticipantName + ': ' + res[i].getErrors()[0].getMessage()); }
		}
	}

	public void finish(Database.BatchableContext bc) {
		List<String> lineas = new List<String>{
			'Plantilla: ' + plantilla, 'Cliente: ' + cliente + (ramo == null ? '' : ' · ramo ' + ramo),
			'Enviados: ' + enviados, 'Omitidos (correo repetido o genérico): ' + omitidos, 'No enviados: ' + errores.size() };
		if (!errores.isEmpty()) {
			lineas.add('');
			lineas.add('Detalle de los que no se enviaron:');
			lineas.addAll(errores);
		}
		List<Account> cuentas = [SELECT Id FROM Account WHERE Name = :cliente ORDER BY CreatedDate LIMIT 1];
		Database.insert(new Task(WhatId = cuentas.isEmpty() ? null : cuentas[0].Id, Status = 'Completed', ActivityDate = Date.today(),
			Priority = 'Normal', Subject = ('Envío de correos · ' + plantilla + ': ' + enviados + ' enviados'
				+ (errores.isEmpty() ? '' : ', ' + errores.size() + ' sin enviar')).left(255),
			Description = String.join(lineas, '\n').left(32000)), false);
	}

	// Correo de un titular: la plantilla (con sus campos de Salesforce, si los tiene) y los marcadores {{...}} llenos.
	@TestVisible
	private static Messaging.SingleEmailMessage mensaje(EmailTemplate t, Boolean conCampos, InsurancePolicyParticipant p) {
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
		Messaging.SingleEmailMessage m = new Messaging.SingleEmailMessage();
		m.setSubject(PlantillaCorreo.llenar(asunto, v, null, false));
		if (html != null) { m.setHtmlBody(PlantillaCorreo.llenar(html, v, null, true)); }
		if (texto != null) { m.setPlainTextBody(PlantillaCorreo.llenar(texto, v, null, false)); }
		return m;
	}

	private static Boolean contiene(String s, String x) { return s != null && s.contains(x); }
}
