/**
 * @creation date: 04/12/2026
 * @author: Sergio Uribe Toledo - Volestra
 * @description: Envío de correos a muchos asegurados de una póliza en segundo plano (como la consola de envíos masivos):
 *               cada lote se envía con ParticipantesPolizaController.enviarCorreo en su propia transacción (límites de Apex
 *               asíncronos) y el envío sigue aunque se cierre la pantalla. Al terminar deja una tarea en la póliza con el
 *               resumen y le avisa por correo a quien lo lanzó (ese aviso no consume el cupo diario de correos).
 */
public with sharing class EnvioCorreosAseguradosBatch implements Database.Batchable<Id>, Database.Stateful {

	private Id policyId;
	private List<Id> participanteIds;
	private Id plantillaId;
	private Boolean adjuntar;
	private String correosJson;
	private String copias;

	// Resumen de todos los lotes.
	@TestVisible private Integer enviados = 0;
	@TestVisible private List<String> errores = new List<String>();
	private Set<String> concluidos = new Set<String>();

	public EnvioCorreosAseguradosBatch(Id policyId, List<Id> participanteIds, Id plantillaId, Boolean adjuntar, String correosJson, String copias) {
		this.policyId = policyId;
		this.participanteIds = participanteIds;
		this.plantillaId = plantillaId;
		this.adjuntar = adjuntar == true;
		this.correosJson = correosJson;
		this.copias = copias;
	}

	public Iterable<Id> start(Database.BatchableContext bc) {
		return participanteIds;
	}

	public void execute(Database.BatchableContext bc, List<Id> lote) {
		try {
			Map<String, Object> r = ParticipantesPolizaController.enviarCorreo(policyId, lote, plantillaId, adjuntar, correosJson, copias);
			enviados += r.get('enviados') == null ? 0 : (Integer) r.get('enviados');
			if (r.get('errores') != null) { errores.addAll((List<String>) r.get('errores')); }
			if (r.get('concluidos') != null) { concluidos.addAll((List<String>) r.get('concluidos')); }
		} catch (Exception e) {
			errores.add(lote.size() + ' asegurados de un lote no se enviaron: ' + e.getMessage());
		}
	}

	public void finish(Database.BatchableContext bc) {
		InsurancePolicy pol = [SELECT Name FROM InsurancePolicy WHERE Id = :policyId LIMIT 1];
		Integer noEnviados = participanteIds.size() - enviados;
		String asunto = ('Envío de correos · ' + pol.Name + ': ' + enviados + ' enviados'
			+ (noEnviados > 0 ? ', ' + noEnviados + ' sin enviar' : '')).left(255);
		List<String> lineas = new List<String>{ 'Asegurados en el envío: ' + participanteIds.size(), 'Enviados: ' + enviados,
			'Sin enviar (quedan pendientes): ' + noEnviados };
		if (!concluidos.isEmpty()) { lineas.add('Movimientos concluidos: ' + String.join(new List<String>(concluidos), ', ')); }
		if (!errores.isEmpty()) {
			lineas.add('');
			lineas.add('Detalle de los que no se enviaron:');
			lineas.addAll(errores);
		}
		String detalle = String.join(lineas, '\n');
		Database.insert(new Task(WhatId = policyId, Status = 'Completed', ActivityDate = Date.today(), Priority = 'Normal',
			Subject = asunto, Description = detalle.left(32000)), false);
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
}
