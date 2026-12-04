/**
 * @creation date: 18/11/2026
 * @author: Sergio Uribe Toledo - Volestra
 * @description: Pruebas unitarias de PortalPolizasMovimientos (acciones del sitio en las pestañas de Salesforce).
 */
@isTest
private class PortalPolizasMovimientosTest {

	/**
	 * @creation date: 18/11/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Arma una póliza de prueba con los datos que exige la validación del org.
	 * @param cuenta: Id de la cuenta asegurada
	 * @param numero: Número de póliza
	 * @return Póliza sin insertar
	 */
	static InsurancePolicy poliza(Id cuenta, String numero) {
		String etapa = 'Prospecting';
		for (OpportunityStage s : [
			SELECT MasterLabel FROM OpportunityStage WHERE IsActive = true AND IsClosed = false ORDER BY SortOrder LIMIT 1
		]) { etapa = s.MasterLabel; }
		Opportunity opp = new Opportunity(Name = 'Opp ' + numero, AccountId = cuenta, StageName = etapa,
			CloseDate = Date.today().addDays(30));
		for (Schema.PicklistEntry pe : Opportunity.Ramo__c.getDescribe().getPicklistValues()) {
			if (pe.isActive()) { opp.Ramo__c = pe.getValue(); break; }
		}
		insert opp;
		InsurancePolicy p = new InsurancePolicy(Moneda__c = 'MXN', Name = numero, NameInsuredId = cuenta, Status = 'Inicial', Ramo__c = 'GMM',
			PremiumAmount = 1000, PaymentDueDate = Date.today().addDays(30), SourceOpportunityId = opp.Id,
			EffectiveDate = Datetime.now().addDays(-10), ExpirationDate = Datetime.now().addDays(355));
		for (Schema.PicklistEntry pe : InsurancePolicy.PremiumFrequency.getDescribe().getPicklistValues()) {
			if (pe.isActive()) { p.PremiumFrequency = pe.getValue(); break; }
		}
		return p;
	}

	static String rolAsegurado() {
		for (Schema.PicklistEntry pe : InsurancePolicyParticipant.Role.getDescribe().getPicklistValues()) {
			if (pe.getValue().toLowerCase().contains('asegurado')) { return pe.getValue(); }
		}
		return InsurancePolicyParticipant.Role.getDescribe().getPicklistValues()[0].getValue();
	}

	static Object ejecutar(Id policyId, String accion, Map<String, Object> params) {
		return PortalPolizasMovimientos.ejecutar(policyId, null, accion, JSON.serialize(params));
	}

	static String error(Id policyId, String accion, Map<String, Object> params) {
		try {
			ejecutar(policyId, accion, params);
			return null;
		} catch (AuraHandledException e) {
			return e.getMessage();
		}
	}

	/** Registros que usan las pruebas de acciones del sitio. */
	class Datos {
		Account empresa;
		Contact empleado;
		InsurancePolicy pol;
		InsurancePolicy ajena;
		InsurancePolicyParticipant titular;
		InsurancePolicyParticipant enAjena;
		Id documentoEndoso;
	}

	/**
	 * @creation date: 04/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Arma la póliza del contratante con un empleado asegurado y un endoso con su documento, una póliza
	 * anterior de la misma empresa y una póliza ajena donde también está el empleado. Deja al contratante como usuario
	 * del sitio. Cada prueba la arma aparte para tener su propio límite de consultas: cada acción del sitio revisa el
	 * acceso a la póliza (también por las cuentas filiales del grupo).
	 * @return Registros creados
	 */
	static Datos datos() {
		Datos d = new Datos();
		d.empresa = new Account(Name = 'Empresa Movimientos');
		Account otra = new Account(Name = 'Otra Movimientos');
		insert new List<Account>{ d.empresa, otra };
		d.empleado = new Contact(LastName = 'Empleado', AccountId = d.empresa.Id);
		insert d.empleado;
		d.pol = poliza(d.empresa.Id, 'MOV-001');
		InsurancePolicy anterior = poliza(d.empresa.Id, 'MOV-000');
		d.ajena = poliza(otra.Id, 'MOV-999');
		insert new List<InsurancePolicy>{ d.pol, anterior, d.ajena };
		String rol = rolAsegurado();
		d.titular = new InsurancePolicyParticipant(InsurancePolicyId = d.pol.Id,
			PrimaryParticipantContactId = d.empleado.Id, Role = rol, ParticipantCode = '1', IsActiveParticipant = true);
		InsurancePolicyParticipant enAnterior = new InsurancePolicyParticipant(InsurancePolicyId = anterior.Id,
			PrimaryParticipantContactId = d.empleado.Id, Role = rol, ParticipantCode = '1', IsActiveParticipant = true);
		d.enAjena = new InsurancePolicyParticipant(InsurancePolicyId = d.ajena.Id,
			PrimaryParticipantContactId = d.empleado.Id, Role = rol, ParticipantCode = '1', IsActiveParticipant = true);
		insert new List<InsurancePolicyParticipant>{ d.titular, enAnterior, d.enAjena };
		InsurancePolicyTransaction endoso = new InsurancePolicyTransaction(InsurancePolicyId = d.pol.Id,
			Name = 'Endoso A0001 - MOV-001', TransactionNumber = 'A0001', Category = 'Endorsement',
			EffectiveFromDate = Date.today().addDays(-3));
		insert endoso;
		ContentVersion cv = new ContentVersion(Title = 'Endoso A0001', PathOnClient = 'Endoso A0001.pdf',
			VersionData = Blob.valueOf('pdf'), FirstPublishLocationId = endoso.Id);
		insert cv;
		d.documentoEndoso = [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :cv.Id].ContentDocumentId;
		PortalPolizasController.cuentaPrueba = d.empresa.Id;
		return d;
	}

	/**
	 * @creation date: 18/11/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: El contratante consulta endosos, descarga el documento de un endoso y busca a un asegurado en otras
	 * pólizas (solo ve las suyas). Se rechazan acciones que no existen y pólizas ajenas.
	 * @return void
	 */
	@isTest
	static void testAccionesDelSitio() {
		Datos d = datos();

		Test.startTest();
		List<Object> endosos = (List<Object>) ejecutar(d.pol.Id, 'EndosoPoliza.getEndosos', new Map<String, Object>());
		Map<String, Object> doc = (Map<String, Object>) ejecutar(d.pol.Id, 'Documento.descargar',
			new Map<String, Object>{ 'documentId' => d.documentoEndoso });
		Map<String, Object> otras = (Map<String, Object>) ejecutar(d.pol.Id, 'OtrasPolizas.buscar',
			new Map<String, Object>{ 'registroId' => d.titular.Id, 'contextoId' => d.pol.Id });
		String noExiste = error(d.pol.Id, 'Otra.accion', new Map<String, Object>());
		String polizaAjena = error(d.ajena.Id, 'EndosoPoliza.getEndosos', new Map<String, Object>());
		Test.stopTest();

		System.assertNotEquals(null, endosos);
		System.assertEquals('Endoso A0001.pdf', doc.get('nombre'));
		System.assertEquals('application/pdf', doc.get('mime'));
		System.assertEquals(EncodingUtil.base64Encode(Blob.valueOf('pdf')), doc.get('base64'));
		for (Object o : (List<Object>) otras.get('polizas')) {
			System.assertNotEquals(d.ajena.Id, (Id) ((Map<String, Object>) o).get('polizaId'), 'No muestra pólizas de otros clientes');
		}
		System.assertEquals(true, otras.get('portal'));
		System.assertEquals('Acción no disponible en el sitio.', noExiste);
		System.assertNotEquals(null, polizaAjena, 'Rechaza una póliza ajena');
	}

	/**
	 * @creation date: 04/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Archivos del asegurado en el sitio: se listan y se descargan, pero no se cargan. Solo se descargan
	 * los archivos de ese asegurado y se rechazan los registros de otra póliza.
	 * @return void
	 */
	@isTest
	static void testArchivosDelSitio() {
		Datos d = datos();
		ContentVersion ine = new ContentVersion(Title = 'ine', PathOnClient = 'ine.pdf', VersionData = Blob.valueOf('ine'),
			FirstPublishLocationId = d.empleado.Id);
		insert ine;
		Id archivoAsegurado = [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :ine.Id].ContentDocumentId;

		Test.startTest();
		List<String> cargas = new List<String>();
		for (String accion : new List<String>{ 'Archivos.subir', 'MovimientosColectivo.subirArchivo', 'MovimientosColectivo.subirDocumentoBaja' }) {
			cargas.add(error(d.pol.Id, accion, new Map<String, Object>{ 'participanteId' => d.titular.Id, 'recordId' => d.pol.Id,
				'nombre' => 'x.pdf', 'base64' => 'eA==' }));
		}
		Map<String, Object> deAsegurado = (Map<String, Object>) ejecutar(d.pol.Id, 'MovimientosColectivo.archivosAsegurado',
			new Map<String, Object>{ 'registroId' => d.titular.Id });
		Map<String, Object> descargaAsegurado = (Map<String, Object>) ejecutar(d.pol.Id, 'Documento.descargar',
			new Map<String, Object>{ 'documentId' => archivoAsegurado, 'participanteId' => d.titular.Id });
		String archivoAjeno = error(d.pol.Id, 'Documento.descargar',
			new Map<String, Object>{ 'documentId' => d.documentoEndoso, 'participanteId' => d.titular.Id });
		String deOtraPoliza = error(d.pol.Id, 'MovimientosColectivo.archivosAsegurado',
			new Map<String, Object>{ 'registroId' => d.enAjena.Id });
		Test.stopTest();

		for (String c : cargas) { System.assertEquals('Acción no disponible en el sitio.', c, 'En el sitio no se cargan archivos'); }
		System.assertEquals(1, ((List<Object>) deAsegurado.get('archivos')).size());
		System.assertEquals('ine.pdf', descargaAsegurado.get('nombre'));
		System.assertEquals('El documento no existe o no tienes acceso a él.', archivoAjeno, 'Solo archivos de ese asegurado');
		System.assertEquals('El registro no es de esta póliza.', deOtraPoliza);
	}

	/**
	 * @creation date: 04/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Correo a los asegurados desde el sitio: se ofrecen las plantillas y se rechaza el envío sin
	 * destinatarios o con un Id que no es de la póliza.
	 * @return void
	 */
	@isTest
	static void testCorreoDelSitio() {
		Datos d = datos();

		Test.startTest();
		List<Map<String, Object>> plantillas = (List<Map<String, Object>>) ejecutar(d.pol.Id, 'Participantes.getPlantillas', new Map<String, Object>());
		String sinDestinatarios = error(d.pol.Id, 'Participantes.enviarCorreo', new Map<String, Object>{ 'participanteIds' => new List<Object>() });
		String idInvalido = error(d.pol.Id, 'Participantes.enviarCorreo', new Map<String, Object>{ 'participanteIds' => new List<Object>{ 'x' } });
		Test.stopTest();

		System.assertNotEquals(null, plantillas);
		System.assertEquals('Selecciona al menos un participante.', sinDestinatarios);
		System.assertEquals('El registro no es de esta póliza.', idInvalido);
	}

	/**
	 * @creation date: 04/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Recorre las demás acciones con datos vacíos (el controlador de Salesforce responde o rechaza igual
	 * que allá) y comprueba que quien no es el contratante (un empleado asegurado) no puede registrar movimientos.
	 * @return void
	 */
	@isTest
	static void testAccionesSinDatosYNoContratante() {
		Datos d = datos();

		Test.startTest();
		for (String accion : new List<String>{ 'MovimientosColectivo.aplicar', 'MovimientosColectivo.compararArchivo',
			'MovimientosFlotilla.aplicar', 'MovimientosFlotilla.compararArchivo', 'MovimientosUbicaciones.aplicar',
			'MovimientosColectivo.cerrarMovimiento', 'EndosoPoliza.registrarEndoso', 'CensoColectivo.analizarCensoPdf',
			'Flotilla.analizarFlotillaPdf' }) {
			try { ejecutar(d.pol.Id, accion, new Map<String, Object>()); } catch (Exception e) { System.debug(accion + ': ' + e.getMessage()); }
		}
		PortalPolizasController.cuentaPrueba = null;
		PortalPolizasController.contactoPrueba = d.empleado.Id;
		String noContratante = error(d.pol.Id, 'MovimientosColectivo.aplicar', new Map<String, Object>{ 'movimientosJson' => '[]' });
		Test.stopTest();

		System.assertEquals('Solo el contratante de la póliza puede registrar movimientos.', noContratante);
	}

	/**
	 * @creation date: 20/11/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Lo que el contratante registra en las pestañas del sitio crea el caso de la solicitud (una sola vez
	 * por folio), igual que una solicitud enviada desde Solicitudes.
	 * @return void
	 */
	@isTest
	static void testCasoDelSitio() {
		Account empresa = new Account(Name = 'Empresa Caso Sitio');
		insert empresa;
		InsurancePolicy pol = poliza(empresa.Id, 'MOV-CASO');
		insert pol;
		PortalPolizasController.cuentaPrueba = empresa.Id;

		Test.startTest();
		Map<String, Object> r1 = PortalPolizasMovimientos.casoDelSitio(pol.Id, null,
			new Map<String, Object>{ 'solicitud' => 'SOL-0001', 'altas' => 2, 'bajas' => 0, 'cambios' => 0 });
		Map<String, Object> r2 = PortalPolizasMovimientos.casoDelSitio(pol.Id, null,
			new Map<String, Object>{ 'solicitud' => 'SOL-0001', 'altas' => 0, 'bajas' => 1, 'cambios' => 0 });
		Map<String, Object> sinFolio = PortalPolizasMovimientos.casoDelSitio(pol.Id, null, new Map<String, Object>{ 'altas' => 1 });
		Test.stopTest();

		if (EndosoPoliza.tipoCaso() == null) { return; }
		List<Case> casos = [SELECT Solicitud__c, Subject, Origin, Reason, Status FROM Case WHERE InsurancePolicy__c = :pol.Id];
		System.assertEquals(1, casos.size(), 'Un caso por folio');
		System.assertEquals('SOL-0001', casos[0].Solicitud__c);
		System.assertEquals('Sitio Web', casos[0].Origin);
		System.assertEquals(EndosoPoliza.estadoCaso('Solicitado'), casos[0].Status, 'Nace Solicitado');
		System.assert(casos[0].Subject.contains('2 altas'));
		System.assertNotEquals(null, r1.get('caso'));
		System.assertEquals(r1.get('caso'), r2.get('caso'));
		System.assertEquals(null, sinFolio.get('caso'));
	}
}
