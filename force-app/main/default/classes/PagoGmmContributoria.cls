/**
 *   @name: PagoGmmContributoria
 *   @version: 1.0
 *   @creation date: 09/12/2026
 *   @author: Sergio Uribe Toledo - Volestra
 *   @description: Pago directo de GMM contributorio (Foxconn, jubilados e hijos mayores). Desde «Enviar correo» de los
 *                 movimientos de asegurados de la póliza, con la plantilla «Pago directo GMM FOXCONN», cada titular recibe
 *                 cuánto paga por su certificado (la suma de la prima de su familia) y los datos de la transferencia.
 *                 - Solo en las pólizas de la etiqueta personalizada Polizas_Pago_Directo_GMM.
 *                 - La CLABE es la misma para todos: la de la etiqueta personalizada CLABE_Pago_Directo_GMM. Si no es una CLABE
 *                   válida de STP no se envía nada.
 *                 - El concepto lleva la póliza, el certificado y el apellido paterno («GMG27888 CERT 999 PEREZ»): identifica el
 *                   pago, porque todos pagan a la misma cuenta. La referencia numérica es el certificado.
 *                 - Va un correo por certificado, aunque dos titulares compartan la misma dirección.
 *                 - No marca «correo enviado» ni concluye el movimiento: la bienvenida sigue pendiente. Lo enviado queda en
 *                   una tarea de la póliza.
 */
public with sharing class PagoGmmContributoria {

	public static final String PLANTILLA = 'Pago_Directo_GMM_Foxconn';
	public static final String RESPUESTA = 'tramitesfii@avanzaseguro.com';
	static final String LIGA_FORMATO = 'LINK_FORMATO_FACTURACION';
	// La plantilla dice que el banco destino es STP: sus CLABE empiezan con 646.
	static final String BANCO_STP = '646';

	/**
	 * @creation date: 09/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Envía los datos de pago a los titulares elegidos (un dependiente elegido cuenta como su titular), desde
	 *               info@avanzaseguro.com y con respuesta a tramitesfii@avanzaseguro.com.
	 * @param policyId: póliza
	 * @param participanteIds: asegurados elegidos (máximo 50)
	 * @param fechaLimite: «Paga a más tardar» (AAAA-MM-DD)
	 * @param copias: correos que reciben copia de cada correo (opcional, máximo 5)
	 * @return {enviados, enviadosIds (titulares), errores}
	 */
	@AuraEnabled
	public static Map<String, Object> enviar(Id policyId, List<Id> participanteIds, String fechaLimite, String copias) {
		if (participanteIds == null || participanteIds.isEmpty()) { throw CensoColectivoController.error('Selecciona al menos un asegurado.'); }
		if (participanteIds.size() > 50) { throw CensoColectivoController.error('Envía máximo 50 correos a la vez.'); }
		Date limite = fecha(fechaLimite);
		if (limite == null) { throw CensoColectivoController.error('Captura la fecha límite de pago.'); }
		if (limite < Date.today()) { throw CensoColectivoController.error('La fecha límite de pago ya pasó.'); }
		List<String> cc = RenovacionGmmContributoria.correos(copias);
		InsurancePolicy pol = polizaDe(policyId);
		String falta = faltaEnPoliza(pol);
		if (falta != null) { throw CensoColectivoController.error(falta); }
		EmailTemplate tpl = plantilla();

		Set<Id> elegidos = new Set<Id>(participanteIds);
		List<String> errores = new List<String>();
		List<String> renglones = new List<String>();
		List<Id> enviadosIds = new List<Id>();
		List<Messaging.SingleEmailMessage> mensajes = new List<Messaging.SingleEmailMessage>();
		List<RenovacionGmmContributoria.Familia> destinos = new List<RenovacionGmmContributoria.Familia>();
		List<OrgWideEmailAddress> owe = [SELECT Id FROM OrgWideEmailAddress WHERE Address = :AvisoRenovacionPoliza.CORREO_SERVICIO LIMIT 1];
		for (RenovacionGmmContributoria.Familia f : RenovacionGmmContributoria.familias(policyId)) {
			Boolean va = false;
			for (InsurancePolicyParticipant m : f.miembros) { va = va || elegidos.contains(m.Id); }
			if (!va) { continue; }
			String motivo = String.isBlank(f.correo) ? 'no tiene correo.'
				: (String.isBlank(CensoColectivoController.certificadoLimpio(f.titular.ParticipantCode)) ? 'no tiene certificado.'
				: (String.isBlank(apellidoPaterno(f.titular)) ? 'no tiene un contacto con apellido.' : RenovacionGmmContributoria.faltaPrima(f)));
			if (motivo != null) { errores.add(f.titular.ParticipantName + ': ' + motivo); continue; }
			Messaging.SingleEmailMessage m = armar(f, pol, limite, tpl);
			m.setToAddresses(new List<String>{ f.correo });
			if (!cc.isEmpty()) { m.setCcAddresses(cc); }
			if (!owe.isEmpty()) { m.setOrgWideEmailAddressId(owe[0].Id); }
			m.setReplyTo(RESPUESTA);
			m.setSaveAsActivity(false);
			mensajes.add(m);
			destinos.add(f);
		}
		if (!mensajes.isEmpty()) {
			List<Messaging.SendEmailResult> res;
			try {
				res = Messaging.sendEmail(mensajes, false);
			} catch (Exception ex) {
				throw CensoColectivoController.error('No se pudo enviar el correo: ' + ex.getMessage()
					+ ' Revisa en Configuración › Entregabilidad que el acceso esté en «Todo el email».');
			}
			for (Integer i = 0; i < res.size(); i++) {
				InsurancePolicyParticipant t = destinos[i].titular;
				if (!res[i].isSuccess()) { errores.add(t.ParticipantName + ': ' + res[i].getErrors()[0].getMessage()); continue; }
				enviadosIds.add(t.Id);
				renglones.add(concepto(pol.Name, t) + ' · ' + t.ParticipantName + ' · ' + destinos[i].correo + ' · '
					+ CorreoCotizacionAuto.moneda(total(destinos[i])));
			}
		}
		if (!enviadosIds.isEmpty()) {
			// Lo que se le pidió pagar a cada quien, para cotejarlo con los comprobantes.
			Database.insert(new Task(WhatId = policyId, Status = 'Completed', ActivityDate = Date.today(), Priority = 'Normal',
				Subject = ('Datos de pago · ' + pol.Name + ': ' + enviadosIds.size() + ' enviados').left(255),
				Description = ('Pagar a más tardar: ' + PlantillaCorreo.fecha(limite) + '\nCLABE: ' + System.Label.CLABE_Pago_Directo_GMM + '\n\n'
					+ String.join(renglones, '\n')).left(32000)), false);
		}
		return new Map<String, Object>{ 'enviados' => enviadosIds.size(), 'enviadosIds' => enviadosIds, 'errores' => errores };
	}

	/**
	 * @creation date: 09/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Arma el correo de una familia con la plantilla, sin destinatarios.
	 * @param f: titular con su familia
	 * @param pol: póliza (ver polizaDe)
	 * @param limite: «Paga a más tardar»
	 * @param tpl: plantilla
	 * @return correo con asunto y cuerpo
	 */
	@TestVisible
	private static Messaging.SingleEmailMessage armar(RenovacionGmmContributoria.Familia f, InsurancePolicy pol, Date limite, EmailTemplate tpl) {
		Map<String, String> etiquetas = new Map<String, String>();
		for (Schema.PicklistEntry pe : InsurancePolicyParticipant.RelationshipToInsured.getDescribe().getPicklistValues()) {
			etiquetas.put(pe.getValue(), pe.getLabel());
		}
		List<Map<String, String>> filas = new List<Map<String, String>>();
		for (InsurancePolicyParticipant m : f.miembros) {
			String parentesco = m.Id == f.titular.Id ? 'Titular'
				: CensoColectivoController.parentescoPolizaVisible(m.RelationshipToInsured, etiquetas);
			filas.add(new Map<String, String>{ 'ASEGURADO' => RenovacionGmmContributoria.nombreVisible(m.ParticipantName),
				'PARENTESCO' => String.isBlank(parentesco) ? 'Dependiente' : parentesco,
				'PRIMA' => CorreoCotizacionAuto.moneda(RenovacionGmmContributoria.primaDe(m)) });
		}
		String pila = f.titular.PrimaryParticipantContact?.FirstName;
		Map<String, String> v = new Map<String, String>{
			'NOMBRE' => String.isBlank(pila) ? f.nombrePila : RenovacionGmmContributoria.nombreVisible(pila),
			'NOMBRE_COMPLETO' => RenovacionGmmContributoria.nombreVisible(f.titular.ParticipantName),
			'POLIZA' => pol.Name, 'CERTIFICADO' => sinCeros(f.titular.ParticipantCode),
			'GRUPO' => grupo(pol.Categoria__c), 'INICIO' => PlantillaCorreo.fecha(pol.EffectiveDate.date()),
			'FIN' => PlantillaCorreo.fecha(pol.ExpirationDate.date()), 'CLABE' => System.Label.CLABE_Pago_Directo_GMM,
			'CONCEPTO' => concepto(pol.Name, f.titular), 'REFERENCIA' => sinCeros(f.titular.ParticipantCode).replaceAll('[^0-9]', '').right(7),
			'TOTAL' => CorreoCotizacionAuto.moneda(total(f)), 'FECHA_LIMITE' => PlantillaCorreo.fecha(limite)
		};
		Messaging.SingleEmailMessage m = new Messaging.SingleEmailMessage();
		m.setSubject(PlantillaCorreo.llenar(tpl.Subject, v, null, false));
		m.setHtmlBody(PlantillaCorreo.llenar(tpl.HtmlValue, v, new Map<String, List<Map<String, String>>>{ 'ASEGURADO' => filas }, true));
		return m;
	}

	// Lo que le falta a la póliza para poder enviar; null si está completa.
	@TestVisible
	private static String faltaEnPoliza(InsurancePolicy pol) {
		List<String> permitidas = new List<String>();
		for (String p : System.Label.Polizas_Pago_Directo_GMM.split(',')) { permitidas.add(p.trim()); }
		if (!permitidas.contains(pol.Name)) {
			return 'La plantilla de pago directo solo aplica para las pólizas ' + String.join(permitidas, ', ') + '.';
		}
		if (pol.EffectiveDate == null || pol.ExpirationDate == null) { return 'La póliza no tiene su vigencia completa.'; }
		if (String.isBlank(grupo(pol.Categoria__c))) { return 'Captura la categoría de la póliza: es el grupo que se muestra en el correo.'; }
		if (!clabeValida(System.Label.CLABE_Pago_Directo_GMM)) {
			return 'La CLABE de la etiqueta CLABE_Pago_Directo_GMM no es una CLABE válida de STP: revisa sus 18 dígitos contra el recibo.';
		}
		if (String.isBlank(PlantillaCorreo.recursos().get(LIGA_FORMATO))) {
			return 'Falta la liga del formato de facturación (documento Correo_GMM_Liga_Formato_Facturacion en Correos Avanza).';
		}
		return null;
	}

	// CLABE de STP: 18 dígitos que empiezan con 646, con su dígito de control (pesos 3, 7, 1).
	@TestVisible
	private static Boolean clabeValida(String clabe) {
		if (clabe == null || !Pattern.matches(BANCO_STP + '[0-9]{15}', clabe)) { return false; }
		List<Integer> pesos = new List<Integer>{ 3, 7, 1 };
		Integer suma = 0;
		for (Integer i = 0; i < 17; i++) { suma += Math.mod(Integer.valueOf(clabe.substring(i, i + 1)) * pesos[Math.mod(i, 3)], 10); }
		return Math.mod(10 - Math.mod(suma, 10), 10) == Integer.valueOf(clabe.substring(17));
	}

	// «GMG27888 CERT 999 PEREZ»: sin guiones ni acentos (varios bancos no los aceptan) y máximo 40 caracteres, lo que
	// admite SPEI.
	@TestVisible
	private static String concepto(String poliza, InsurancePolicyParticipant titular) {
		return (soloAlfanumerico(poliza) + ' CERT ' + soloAlfanumerico(sinCeros(titular.ParticipantCode)) + ' ' + apellidoPaterno(titular)).left(40).trim();
	}

	// Primer apellido del contacto, con sus partículas: «PÉREZ EJEMPLO» -> «PEREZ», «DE LEÓN EJEMPLO» -> «DE LEON».
	@TestVisible
	private static String apellidoPaterno(InsurancePolicyParticipant titular) {
		String apellidos = CensoColectivoController.llave(titular.PrimaryParticipantContact?.LastName).toUpperCase().replaceAll('[^A-Z ]', '').normalizeSpace();
		List<String> r = new List<String>();
		for (String p : apellidos.split(' ')) {
			r.add(p);
			if (!RenovacionGmmContributoria.PARTICULAS.contains(p)) { break; }
		}
		return String.join(r, ' ');
	}

	// «00 HIJOS MAYORES» -> «Hijos mayores».
	@TestVisible
	private static String grupo(String categoria) {
		return String.isBlank(categoria) ? '' : categoria.trim().replaceFirst('^[0-9]+\\s*', '').toLowerCase().capitalize();
	}

	// «0000000005» -> «5».
	private static String sinCeros(String certificado) {
		String c = CensoColectivoController.certificadoLimpio(certificado);
		return c == null ? '' : c.replaceFirst('^0+(?=.)', '');
	}

	private static String soloAlfanumerico(String s) { return s == null ? '' : s.toUpperCase().replaceAll('[^A-Z0-9]', ''); }

	private static Decimal total(RenovacionGmmContributoria.Familia f) {
		Decimal t = 0;
		for (InsurancePolicyParticipant m : f.miembros) { t += RenovacionGmmContributoria.primaDe(m); }
		return t;
	}

	@TestVisible
	private static InsurancePolicy polizaDe(Id policyId) {
		List<InsurancePolicy> ps = [SELECT Id, Name, EffectiveDate, ExpirationDate, Categoria__c FROM InsurancePolicy WHERE Id = :policyId LIMIT 1];
		if (ps.isEmpty()) { throw CensoColectivoController.error('No se encontró la póliza.'); }
		return ps[0];
	}

	@TestVisible
	private static EmailTemplate plantilla() {
		List<EmailTemplate> tpls = [SELECT Subject, HtmlValue FROM EmailTemplate WHERE DeveloperName = :PLANTILLA AND IsActive = true LIMIT 1];
		if (tpls.isEmpty()) { throw CensoColectivoController.error('No existe la plantilla «' + PLANTILLA + '».'); }
		return tpls[0];
	}

	private static Date fecha(String s) {
		if (String.isBlank(s)) { return null; }
		try { return Date.valueOf(s.left(10)); } catch (Exception e) { return null; }
	}
}
