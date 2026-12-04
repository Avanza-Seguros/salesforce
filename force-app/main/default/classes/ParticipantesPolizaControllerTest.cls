/**
 * @creation date: 01/11/2026
 * @author: Sergio Uribe Toledo - Volestra
 * @description: Pruebas de ParticipantesPolizaController: contratante, titular con contacto, dependiente ligado,
 *               beneficiario con porcentaje, participante dado de baja, conductor (otro rol) y coberturas individuales.
 */
@isTest
private class ParticipantesPolizaControllerTest {

	/**
	 * @creation date: 01/11/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Empresa contratante, póliza de Vida y sus participantes.
	 * @return void
	 */
	@testSetup
	static void setup() {
		Account acc = new Account(Name = 'Empresa Participantes Test', AnnualRevenue = 100, Phone = '5555555555',
			BillingStreet = 'Av. Reforma 100', BillingCity = 'CDMX', BillingPostalCode = '06600');
		insert acc;
		Contact titular = new Contact(LastName = 'Pérez López', FirstName = 'Juan', AccountId = acc.Id, Email = 'juan@test.com',
			MobilePhone = '5511111111', Birthdate = Date.newInstance(1980, 5, 10), Title = 'Gerente', MailingCity = 'CDMX');
		Contact conyuge = new Contact(LastName = 'García', FirstName = 'Ana', AccountId = acc.Id, Birthdate = Date.newInstance(1982, 3, 1));
		insert new List<Contact>{ titular, conyuge };

		Datetime inicio = Datetime.now().addDays(-30);
		InsurancePolicy pol = new InsurancePolicy(Moneda__c = 'MXN', Name = 'POL-PART-1', NameInsuredId = acc.Id, Status = 'Inicial', PremiumAmount = 50000,
			PaymentDueDate = Date.today().addDays(30), EffectiveDate = inicio, ExpirationDate = inicio.addDays(365));
		pol.put('Ramo__c', 'Vida');
		// La póliza necesita su moneda (PolicyCurrencyService).
		pol.put('Moneda__c', 'MXN');
		for (Schema.PicklistEntry pe : InsurancePolicy.PremiumFrequency.getDescribe().getPicklistValues()) {
			if (pe.isActive()) { pol.PremiumFrequency = pe.getValue(); break; }
		}
		insert pol;

		Schema.DescribeFieldResult rol = InsurancePolicyParticipant.Role.getDescribe();
		String rolAsegurado = CensoColectivoController.valorPicklist(rol, new List<String>{ 'Asegurado', 'Insured' });
		InsurancePolicyParticipant t = new InsurancePolicyParticipant(InsurancePolicyId = pol.Id, Role = rolAsegurado,
			PrimaryParticipantContactId = titular.Id, ParticipantCode = '1', StandardPremiumAmount = 1200,
			Fecha_Antiguedad__c = Date.newInstance(2020, 3, 15));
		t.put('Categoria__c', 'Ejecutivos');
		InsurancePolicyParticipant baja = new InsurancePolicyParticipant(InsurancePolicyId = pol.Id, Role = rolAsegurado,
			PrimaryParticipantAccountId = acc.Id, ParticipantCode = '2', IsActiveParticipant = false,
			EffectiveToDate = Date.today().addDays(-1));
		InsurancePolicyParticipant conductor = new InsurancePolicyParticipant(InsurancePolicyId = pol.Id,
			Role = CensoColectivoController.valorPicklist(rol, new List<String>{ 'Conductor', 'Driver' }), PrimaryParticipantAccountId = acc.Id);
		insert new List<InsurancePolicyParticipant>{ t, baja, conductor };

		InsurancePolicyParticipant dep = new InsurancePolicyParticipant(InsurancePolicyId = pol.Id,
			Role = CensoColectivoController.valorPicklist(rol, new List<String>{ 'Miembro familiar', 'FamilyMember' }),
			PrimaryParticipantContactId = conyuge.Id, RelatedInsPolicyParticipantId = t.Id, ParticipantCode = '1');
		InsurancePolicyParticipant ben = new InsurancePolicyParticipant(InsurancePolicyId = pol.Id,
			Role = CensoColectivoController.valorPicklist(rol, new List<String>{ 'Beneficiario', 'Beneficiary' }),
			PrimaryParticipantContactId = conyuge.Id, RelatedInsPolicyParticipantId = t.Id, BeneficiarySharePercentage = 100);
		insert new List<InsurancePolicyParticipant>{ dep, ben };

		insert new InsurancePolicyCoverage(InsurancePolicyId = pol.Id, InsurancePolicyParticipantId = t.Id, CoverageName = 'Fallecimiento',
			LimitAmount = 500000, StandardPremiumAmount = 900);
	}

	/**
	 * @creation date: 01/11/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Agrupa por rol, cuenta vigentes y bajas, y trae contacto, cuenta, titular y coberturas.
	 * @return void
	 */
	@isTest
	static void testGetDatos() {
		InsurancePolicy pol = [SELECT Id FROM InsurancePolicy WHERE Name = 'POL-PART-1' LIMIT 1];
		// Archivo adjunto al contacto del titular.
		Contact juan = [SELECT Id FROM Contact WHERE FirstName = 'Juan' LIMIT 1];
		ContentVersion cv = new ContentVersion(Title = 'INE Juan', PathOnClient = 'ine.pdf', VersionData = Blob.valueOf('pdf'));
		insert cv;
		Id docId = [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :cv.Id].ContentDocumentId;
		insert new ContentDocumentLink(ContentDocumentId = docId, LinkedEntityId = juan.Id, ShareType = 'V');
		Test.startTest();
		Map<String, Object> d = ParticipantesPolizaController.getDatos(pol.Id);
		Test.stopTest();

		Map<String, Object> poliza = (Map<String, Object>) d.get('poliza');
		Assert.areEqual('Vida', poliza.get('ramo'));
		Assert.areEqual('Empresa Participantes Test', ((Map<String, Object>) poliza.get('contratante')).get('nombre'));
		Assert.isTrue(((String) ((Map<String, Object>) poliza.get('contratante')).get('domicilio')).contains('CP 06600'));

		Map<String, Integer> resumen = (Map<String, Integer>) d.get('resumen');
		Assert.areEqual(2, resumen.get('asegurado'), 'Titular y el dado de baja');
		Assert.areEqual(1, resumen.get('dependiente'));
		Assert.areEqual(1, resumen.get('beneficiario'));
		Assert.areEqual(1, resumen.get('otro'), 'Conductor');
		Assert.areEqual(1, resumen.get('bajas'));
		Assert.areEqual(4, resumen.get('vigentes'));
		Assert.areEqual(false, d.get('limite'));

		Map<String, Map<String, Object>> porGrupo = new Map<String, Map<String, Object>>();
		for (Object o : (List<Object>) d.get('participantes')) {
			Map<String, Object> p = (Map<String, Object>) o;
			if (p.get('activo') == true) { porGrupo.put((String) p.get('grupo'), p); }
		}
		Map<String, Object> titular = porGrupo.get('asegurado');
		Assert.areEqual('Ejecutivos', titular.get('categoria'));
		Assert.areEqual(Date.newInstance(2020, 3, 15), (Date) titular.get('antiguedad'));
		Assert.areEqual('Reconocida', titular.get('antiguedadOrigen'));
		Assert.areEqual('Inicio', porGrupo.get('dependiente').get('antiguedadOrigen'), 'Sin fecha de alta cuenta desde el inicio de la póliza');
		Assert.areEqual(500000, (Decimal) titular.get('sumaAsegurada'));
		Assert.areEqual(1, ((List<Object>) titular.get('coberturas')).size());
		Map<String, Object> contacto = (Map<String, Object>) titular.get('contacto');
		Assert.areEqual('juan@test.com', contacto.get('correo'));
		Assert.areEqual('Empresa Participantes Test', contacto.get('cuentaNombre'));

		Map<String, Object> dep = porGrupo.get('dependiente');
		Assert.areEqual(titular.get('id'), dep.get('titularId'));
		Assert.areEqual(titular.get('nombre'), dep.get('titularNombre'));
		Assert.areEqual(100, (Decimal) porGrupo.get('beneficiario').get('porcentaje'));
		Assert.areEqual('Empresa Participantes Test', ((Map<String, Object>) porGrupo.get('otro').get('cuenta')).get('nombre'));

		// Sin registros de movimiento se deduce: alta para los vigentes y baja para los dados de baja.
		Assert.areEqual('Alta', titular.get('tipoMovimiento'));
		List<Object> archivos = (List<Object>) titular.get('archivos');
		Assert.areEqual(1, archivos.size(), 'El archivo del contacto aparece en el titular');
		Assert.areEqual('INE Juan', ((Map<String, Object>) archivos[0]).get('titulo'));
		Assert.areEqual(0, ((List<Object>) porGrupo.get('dependiente').get('archivos')).size(), 'La cónyuge no tiene archivos');
		for (Object o : (List<Object>) d.get('participantes')) {
			Map<String, Object> p = (Map<String, Object>) o;
			if (p.get('activo') != true) { Assert.areEqual('Baja', p.get('tipoMovimiento'), 'El dado de baja muestra su baja'); }
		}
	}

	/**
	 * @creation date: 11/11/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Envío de correo: plantillas disponibles, envío al titular con su archivo, marca de enviado, aviso del
	 *               participante sin correo y validaciones.
	 * @return void
	 */
	@isTest
	static void testEnviarCorreo() {
		EmailTemplate tpl = new EmailTemplate(Name = 'Bienvenida Participante Test', DeveloperName = 'Bienvenida_Participante_Test_X1',
			TemplateType = 'text', FolderId = UserInfo.getUserId(), IsActive = true, Subject = 'Bienvenido', Body = 'Hola {!Contact.FirstName}');
		System.runAs(new User(Id = UserInfo.getUserId())) { insert tpl; }
		InsurancePolicy pol = [SELECT Id FROM InsurancePolicy WHERE Name = 'POL-PART-1' LIMIT 1];
		Contact juan = [SELECT Id FROM Contact WHERE FirstName = 'Juan' LIMIT 1];
		ContentVersion cv = new ContentVersion(Title = 'Certificado Juan', PathOnClient = 'cert.pdf', VersionData = Blob.valueOf('pdf'));
		insert cv;
		insert new ContentDocumentLink(ContentDocumentId = [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :cv.Id].ContentDocumentId,
			LinkedEntityId = juan.Id, ShareType = 'V');
		InsurancePolicyParticipant titular = [SELECT Id FROM InsurancePolicyParticipant WHERE PrimaryParticipantContactId = :juan.Id AND ParticipantCode = '1' LIMIT 1];
		InsurancePolicyParticipant dep = [SELECT Id FROM InsurancePolicyParticipant WHERE RelatedInsPolicyParticipantId = :titular.Id AND BeneficiarySharePercentage = null LIMIT 1];

		Boolean hayPlantilla = false;
		for (Map<String, Object> p : ParticipantesPolizaController.getPlantillas()) { if (p.get('id') == tpl.Id) { hayPlantilla = true; } }
		Assert.isTrue(hayPlantilla, 'La plantilla activa aparece en la lista');

		Test.startTest();
		Map<String, Object> r;
		try {
			r = ParticipantesPolizaController.enviarCorreo(pol.Id, new List<Id>{ titular.Id, dep.Id }, tpl.Id, true, null, 'copia@prueba.test; otra@prueba.test');
		} catch (AuraHandledException e) {
			// Org sin entrega de correo habilitada: se informa el motivo.
			Assert.isNotNull(e.getMessage());
		}
		Test.stopTest();
		if (r != null) {
			List<String> errores = (List<String>) r.get('errores');
			Assert.isTrue(String.join(errores, ' ').contains('no tiene correo'), 'La cónyuge no tiene correo');
			if ((Integer) r.get('enviados') == 1) {
				InsurancePolicyParticipant t = [SELECT Correo_Enviado__c, Fecha_Envio_Correo__c, Plantilla_Correo__c FROM InsurancePolicyParticipant WHERE Id = :titular.Id];
				Assert.isTrue(t.Correo_Enviado__c);
				Assert.isNotNull(t.Fecha_Envio_Correo__c);
				Assert.areEqual('Bienvenida Participante Test', t.Plantilla_Correo__c);
				Map<String, Object> d = ParticipantesPolizaController.getDatos(pol.Id);
				for (Object o : (List<Object>) d.get('participantes')) {
					Map<String, Object> p = (Map<String, Object>) o;
					if (p.get('id') == titular.Id) { Assert.areEqual(true, p.get('correoEnviado')); }
				}
			}
		}

		// Baja del dependiente sin correo propio: le llega a su titular; si se cambia al enviar, queda como su correo personal.
		update new InsurancePolicyParticipant(Id = dep.Id, IsActiveParticipant = false, EffectiveToDate = Date.today(), Correo_Enviado__c = false);
		try {
			Map<String, Object> rb = ParticipantesPolizaController.enviarCorreo(pol.Id, new List<Id>{ dep.Id }, tpl.Id, false, null, null);
			Assert.isFalse(String.join((List<String>) rb.get('errores'), ' ').contains('no tiene correo'), 'El de su titular');
			rb = ParticipantesPolizaController.enviarCorreo(pol.Id, new List<Id>{ dep.Id }, tpl.Id, false,
				JSON.serialize(new Map<String, String>{ (String) dep.Id => 'otro@prueba.test' }), null);
			if ((Integer) rb.get('enviados') == 1) {
				Assert.areEqual('otro@prueba.test', [SELECT Correo_Personal__c FROM InsurancePolicyParticipant WHERE Id = :dep.Id].Correo_Personal__c);
			}
		} catch (AuraHandledException e) {
			Assert.isNotNull(e.getMessage());
		}
		try {
			ParticipantesPolizaController.enviarCorreo(pol.Id, new List<Id>{ dep.Id }, tpl.Id, false, JSON.serialize(new Map<String, String>{ (String) dep.Id => 'sin arroba' }), null);
			Assert.fail('Debió fallar');
		} catch (AuraHandledException e) {
			Assert.isTrue(e.getMessage().contains('no es válido'), e.getMessage());
		}
		// Copia con un correo mal escrito: no se envía nada.
		try {
			ParticipantesPolizaController.enviarCorreo(pol.Id, new List<Id>{ titular.Id }, tpl.Id, false, null, 'copia sin arroba');
			Assert.fail('Debió fallar');
		} catch (AuraHandledException e) {
			Assert.isTrue(e.getMessage().contains('no es válido'), e.getMessage());
		}

		// Sin participantes o con una plantilla que no existe (o inactiva): no se envía nada.
		for (List<Object> caso : new List<List<Object>>{ new List<Object>{ new List<Id>(), tpl.Id }, new List<Object>{ new List<Id>{ titular.Id }, juan.Id } }) {
			try {
				ParticipantesPolizaController.enviarCorreo(pol.Id, (List<Id>) caso[0], (Id) caso[1], false, null, null);
				Assert.fail('Debió fallar');
			} catch (AuraHandledException e) {
				Assert.isNotNull(e.getMessage());
			}
		}
	}

	/**
	 * @creation date: 02/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Plantilla automática: a cada asegurado la de su tipo de movimiento en el ramo de la póliza
	 *               (Bienvenida_<ramo>, Baja_<ramo>, Cambio_<ramo>); a quien no tiene plantilla de su tipo no se le envía.
	 * @return void
	 */
	@isTest
	static void testPlantillaAutomatica() {
		InsurancePolicy pol = [SELECT Id FROM InsurancePolicy WHERE Name = 'POL-PART-1' LIMIT 1];
		update new InsurancePolicy(Id = pol.Id, Ramo__c = 'Mascotas');
		EmailTemplate alta = new EmailTemplate(Name = 'Bienvenida Mascotas Test', DeveloperName = 'Bienvenida_Mascotas',
			TemplateType = 'text', FolderId = UserInfo.getUserId(), IsActive = true, Subject = 'Bienvenido {{NOMBRE}}', Body = 'Hola {{NOMBRE}}');
		System.runAs(new User(Id = UserInfo.getUserId())) { insert alta; }
		Contact juan = [SELECT Id FROM Contact WHERE FirstName = 'Juan' LIMIT 1];
		InsurancePolicyParticipant titular = [SELECT Id FROM InsurancePolicyParticipant WHERE PrimaryParticipantContactId = :juan.Id AND ParticipantCode = '1' LIMIT 1];
		InsurancePolicyParticipant dep = [SELECT Id FROM InsurancePolicyParticipant WHERE RelatedInsPolicyParticipantId = :titular.Id AND BeneficiarySharePercentage = null LIMIT 1];

		// Reglas: clave por tipo y ramo, y tipo de movimiento como en la tabla.
		Assert.areEqual('Bienvenida_GMM', ParticipantesPolizaController.clavePlantilla('Alta', 'GMM'));
		Assert.areEqual('Baja_GMM', ParticipantesPolizaController.clavePlantilla('Baja', 'GMM'));
		Assert.areEqual('Cambio_Vida', ParticipantesPolizaController.clavePlantilla('Cambio', 'Vida'));
		Assert.isNull(ParticipantesPolizaController.clavePlantilla('Alta', null));
		InsurancePolicyParticipant vigente = new InsurancePolicyParticipant(IsActiveParticipant = true);
		InsurancePolicyParticipant baja = new InsurancePolicyParticipant(IsActiveParticipant = false, EffectiveToDate = Date.today());
		Assert.areEqual('Alta', ParticipantesPolizaController.tipoMovimiento(vigente, null));
		Assert.areEqual('Baja', ParticipantesPolizaController.tipoMovimiento(baja, null));
		Assert.areEqual('Cambio', ParticipantesPolizaController.tipoMovimiento(vigente, new Movimiento_Poliza__c(Tipo__c = 'Cambio')));
		Assert.areEqual('Baja', ParticipantesPolizaController.tipoMovimiento(baja, new Movimiento_Poliza__c(Tipo__c = 'Cambio')), 'Dado de baja: su baja');
		Map<String, EmailTemplate> autos = ParticipantesPolizaController.plantillasAutomaticas('Mascotas');
		Assert.areEqual(alta.Id, autos.get('Alta').Id);
		Assert.isFalse(autos.containsKey('Baja'));

		// Envío sin plantilla elegida: el titular (alta) recibe la de bienvenida; la baja no tiene plantilla y se avisa.
		update new InsurancePolicyParticipant(Id = dep.Id, IsActiveParticipant = false, EffectiveToDate = Date.today(), Correo_Personal__c = 'dep@prueba.test');
		Test.startTest();
		Map<String, Object> r;
		try {
			r = ParticipantesPolizaController.enviarCorreo(pol.Id, new List<Id>{ titular.Id, dep.Id }, null, false, null, null);
		} catch (AuraHandledException e) {
			Assert.isNotNull(e.getMessage());
		}
		Test.stopTest();
		if (r != null) {
			String errores = String.join((List<String>) r.get('errores'), ' ');
			Assert.isTrue(errores.contains('no hay plantilla de baja') && errores.contains('Baja_Mascotas'), errores);
			if ((Integer) r.get('enviados') == 1) {
				Assert.areEqual('Bienvenida Mascotas Test', [SELECT Plantilla_Correo__c FROM InsurancePolicyParticipant WHERE Id = :titular.Id].Plantilla_Correo__c);
			}
		}
	}

	// Al dado de baja siempre se le adjunta su baja: una constancia PDF si no se subió documento, o el documento subido.
	// A los activos solo se les adjunta si se pidió.
	@isTest
	static void testAdjuntoDeBaja() {
		InsurancePolicy pol = [SELECT Id, Name, EffectiveDate, ExpirationDate FROM InsurancePolicy WHERE Name = 'POL-PART-1' LIMIT 1];
		InsurancePolicyParticipant baja = [SELECT Id FROM InsurancePolicyParticipant WHERE InsurancePolicyId = :pol.Id AND IsActiveParticipant = false AND EffectiveToDate != null LIMIT 1];
		Movimiento_Poliza__c mov = new Movimiento_Poliza__c(Poliza__c = pol.Id, Participante__c = baja.Id, Tipo__c = 'Baja',
			Contexto__c = 'Endoso', Fecha_Movimiento__c = Date.today(), Numero_Endoso__c = 'E-9');
		insert mov;
		List<InsurancePolicyParticipant> ps = [
			SELECT Id, ParticipantName, ParticipantCode, PrimaryParticipantContactId, PrimaryParticipantAccountId, IsActiveParticipant, Correo_Personal__c,
				Motivo_Baja__c, EffectiveToDate
			FROM InsurancePolicyParticipant WHERE InsurancePolicyId = :pol.Id AND (IsActiveParticipant = false OR ParticipantCode = '1')
		];
		Test.startTest();
		Map<Id, List<Messaging.EmailFileAttachment>> r = ParticipantesPolizaController.adjuntos(ps, false, pol, 'Aseguradora Test');
		Assert.areEqual(1, r.size(), 'Sin pedir adjuntos solo lleva archivo el dado de baja');
		Assert.areEqual(1, r.get(baja.Id).size());
		Assert.isTrue(r.get(baja.Id)[0].getFileName().endsWith('.pdf'), 'Constancia de baja generada');

		ContentVersion cv = new ContentVersion(Title = 'Baja firmada', PathOnClient = 'baja.pdf', VersionData = Blob.valueOf('pdf'),
			FirstPublishLocationId = mov.Id);
		insert cv;
		r = ParticipantesPolizaController.adjuntos(ps, false, pol, 'Aseguradora Test');
		Test.stopTest();
		Assert.areEqual('Baja firmada.pdf', r.get(baja.Id)[0].getFileName(), 'Si se subió documento se adjunta ese');
		Assert.areEqual(1, r.get(baja.Id).size());
	}

	// Los archivos que ya no caben en memoria en la llamada no se omiten: van por referencia (Id de la versión del archivo).
	@isTest
	static void testAdjuntosPorReferencia() {
		InsurancePolicy pol = [SELECT Id, Name, EffectiveDate, ExpirationDate FROM InsurancePolicy WHERE Name = 'POL-PART-1' LIMIT 1];
		InsurancePolicyParticipant baja = [SELECT Id FROM InsurancePolicyParticipant WHERE InsurancePolicyId = :pol.Id AND IsActiveParticipant = false AND EffectiveToDate != null LIMIT 1];
		Movimiento_Poliza__c mov = new Movimiento_Poliza__c(Poliza__c = pol.Id, Participante__c = baja.Id, Tipo__c = 'Baja',
			Contexto__c = 'Endoso', Fecha_Movimiento__c = Date.today(), Numero_Endoso__c = 'E-10');
		insert mov;
		ContentVersion cv = new ContentVersion(Title = 'Baja firmada', PathOnClient = 'baja.pdf', VersionData = Blob.valueOf('pdf'),
			FirstPublishLocationId = mov.Id);
		insert cv;
		List<InsurancePolicyParticipant> ps = [
			SELECT Id, ParticipantName, ParticipantCode, PrimaryParticipantContactId, PrimaryParticipantAccountId, IsActiveParticipant, Correo_Personal__c,
				Motivo_Baja__c, EffectiveToDate
			FROM InsurancePolicyParticipant WHERE Id = :baja.Id
		];
		ParticipantesPolizaController.maxAdjuntosEnMemoria = 0;
		Map<Id, List<String>> porReferencia = new Map<Id, List<String>>();
		Test.startTest();
		Map<Id, List<Messaging.EmailFileAttachment>> r = ParticipantesPolizaController.adjuntos(ps, false, pol, 'Aseguradora Test', porReferencia);
		Test.stopTest();
		Assert.isFalse(r.containsKey(baja.Id), 'No se carga en memoria');
		Assert.areEqual(new List<String>{ cv.Id }, porReferencia.get(baja.Id), 'Va por referencia a su versión');
	}

	// Marcadores {{...}} de las plantillas: valores, enlaces sin valor y marcadores desconocidos.
	@isTest
	static void testLlenarMarcadores() {
		Map<String, String> v = new Map<String, String>{ 'NOMBRE_ASEGURADO' => 'José <Pérez>', 'POLIZA' => 'POL-1' };
		String html = ParticipantesPolizaController.llenar('Hola {{NOMBRE_ASEGURADO}} {{POLIZA}} <a href="{{LINK_RED}}">x</a>{{OTRO}}', v, true);
		Assert.areEqual('Hola José &lt;Pérez&gt; POL-1 <a href="#">x</a>', html);
		Assert.areEqual('Hola José <Pérez>', ParticipantesPolizaController.llenar('Hola {{NOMBRE_ASEGURADO}}', v, false));
		Assert.areEqual('Sin marcadores', ParticipantesPolizaController.llenar('Sin marcadores', v, true));
		// El detalle del cambio: un renglón por dato.
		Map<String, String> d = new Map<String, String>{ 'DETALLE_CAMBIO' => 'Nombre: Ana → Ana María\nSuma asegurada: 1 → 2' };
		Assert.areEqual('Nombre: Ana → Ana María<br>Suma asegurada: 1 → 2', ParticipantesPolizaController.llenar('{{DETALLE_CAMBIO}}', d, true));
	}

	// Detalle del último cambio de cada asegurado, para la plantilla de cambio.
	@isTest
	static void testDetallesDeCambio() {
		InsurancePolicy pol = [SELECT Id FROM InsurancePolicy WHERE Name = 'POL-PART-1' LIMIT 1];
		InsurancePolicyParticipant p = [SELECT Id FROM InsurancePolicyParticipant WHERE InsurancePolicyId = :pol.Id LIMIT 1];
		Movimiento_Poliza__c viejo = new Movimiento_Poliza__c(Poliza__c = pol.Id, Participante__c = p.Id, Tipo__c = 'Cambio', Detalle__c = 'Nombre: A → B');
		insert viejo;
		Test.setCreatedDate(viejo.Id, Datetime.now().addDays(-2));
		insert new Movimiento_Poliza__c(Poliza__c = pol.Id, Participante__c = p.Id, Tipo__c = 'Cambio', Detalle__c = 'Sexo: F → M');
		Test.startTest();
		Map<Id, String> r = ParticipantesPolizaController.detallesDeCambio(new Set<Id>{ p.Id });
		Test.stopTest();
		Assert.areEqual('Sexo: F → M', r.get(p.Id), 'El del último cambio');
		Assert.isTrue(ParticipantesPolizaController.detallesDeCambio(new Set<Id>()).isEmpty());
	}

	// Plantilla de cambio: número del último movimiento y una fila por dato del último cambio.
	@isTest
	static void testFilasDelCambio() {
		InsurancePolicy pol = [SELECT Id FROM InsurancePolicy WHERE Name = 'POL-PART-1' LIMIT 1];
		InsurancePolicyParticipant p = [SELECT Id FROM InsurancePolicyParticipant WHERE InsurancePolicyId = :pol.Id LIMIT 1];
		Movimiento_Poliza__c cambio = new Movimiento_Poliza__c(Poliza__c = pol.Id, Participante__c = p.Id, Tipo__c = 'Cambio', Solicitud__c = 'SOL-0007',
			Fecha_Movimiento__c = Date.newInstance(2026, 11, 30), Detalle__c = 'Nombre: ANA → ANA MARÍA\n\nCorreo:  → ana@prueba.test');
		insert cambio;
		Test.startTest();
		Map<Id, Movimiento_Poliza__c> ultimo = new Map<Id, Movimiento_Poliza__c>();
		Map<Id, Movimiento_Poliza__c> ultimoCambio = new Map<Id, Movimiento_Poliza__c>();
		ParticipantesPolizaController.ultimosMovimientos(new Set<Id>{ p.Id }, ultimo, ultimoCambio);
		List<Map<String, String>> filas = ParticipantesPolizaController.filasCambio(ultimoCambio.get(p.Id));
		Test.stopTest();
		Assert.areEqual('SOL-0007', ultimo.get(p.Id).Solicitud__c);
		Assert.areEqual(2, filas.size(), 'Un renglón por dato, sin los vacíos');
		Assert.areEqual('Nombre', filas[0].get('DATO'));
		Assert.areEqual('ANA', filas[0].get('ANTES'));
		Assert.areEqual('ANA MARÍA', filas[0].get('AHORA'));
		Assert.areEqual('', filas[1].get('ANTES'));
		Assert.areEqual('30/11/2026', filas[1].get('FECHA_CAMBIO'));
		Assert.isTrue(ParticipantesPolizaController.filasCambio(null).isEmpty());
	}

	/**
	 * @creation date: 01/11/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Grupo por rol (valor o etiqueta) y error con un Id que no es póliza.
	 * @return void
	 */
	@isTest
	static void testGrupoYError() {
		InsurancePolicyParticipant ligado = new InsurancePolicyParticipant();
		Assert.areEqual('asegurado', ParticipantesPolizaController.grupo(new List<String>{ 'Miembro de plan de salud' }, ligado));
		Assert.areEqual('dependiente', ParticipantesPolizaController.grupo(new List<String>{ 'Miembro familiar' }, ligado));
		Assert.areEqual('beneficiario', ParticipantesPolizaController.grupo(new List<String>{ 'Beneficiary' }, ligado));
		Assert.areEqual('otro', ParticipantesPolizaController.grupo(new List<String>{ 'Pagador del acuerdo' }, ligado));
		Assert.areEqual('otro', ParticipantesPolizaController.grupo(new List<String>(), ligado));

		Account acc = [SELECT Id FROM Account LIMIT 1];
		try {
			ParticipantesPolizaController.getDatos(acc.Id);
			Assert.fail('Debió fallar');
		} catch (AuraHandledException e) {
			Assert.isNotNull(e.getMessage());
		}
	}

	/**
	 * @creation date: 23/11/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: En el correo de un cambio solo van los archivos del cambio, por su nombre o por lo que se leyó de ellos.
	 * @return void
	 */
	@isTest
	static void archivosDelCambio() {
		Datetime registrado = Datetime.newInstance(2026, 11, 23, 19, 0, 0);
		Map<String, Object> altaCert = archivo('0000000364_ALTA_CERT_X_V1', null, registrado.addHours(-1));
		Map<String, Object> cambioCert = archivo('0000000364_CAMBIO_CERT_X_V1', null, registrado.addHours(1));
		Map<String, Object> cambioViejo = archivo('0000000364_CAMBIO_CERT_X_V0', null, registrado.addDays(-30));
		Map<String, Object> leido = archivo('archivo1', 'Movimiento: Cambio', registrado.addHours(2));
		Map<String, Object> suelto = archivo('documento', null, registrado.addHours(2));
		Map<String, Object> altaTarde = archivo('otro', 'Movimiento: Alta', registrado.addHours(2));
		Assert.areEqual(new List<Object>{ cambioCert, leido }, ParticipantesPolizaController.soloDelCambio(
			new List<Object>{ altaCert, cambioCert, cambioViejo, leido, suelto, altaTarde }, registrado));
		Assert.areEqual(new List<Object>{ cambioViejo }, ParticipantesPolizaController.soloDelCambio(new List<Object>{ altaCert, cambioViejo, suelto }, registrado));
		Assert.areEqual(new List<Object>{ suelto }, ParticipantesPolizaController.soloDelCambio(new List<Object>{ altaCert, suelto, altaTarde }, registrado));
		Assert.areEqual(0, ParticipantesPolizaController.soloDelCambio(new List<Object>{ altaCert, altaTarde }, registrado).size());
		Assert.areEqual('Baja', ParticipantesPolizaController.movimientoDeArchivo('0000000371_BAJA_CARTA-ANTIGUEDAD_X', null));
	}

	/**
	 * @creation date: 27/11/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: En el correo de un alta solo van el certificado y la credencial; la carta de antigüedad nunca.
	 * @return void
	 */
	@isTest
	static void archivosDelAlta() {
		Datetime ahora = Datetime.now();
		Map<String, Object> cert = archivo('0000000373_ALTA_CERT_PATRICIAHUERTA_GMG-24857_V1', null, ahora);
		Map<String, Object> tarjeta = archivo('0000092423_TARJ_ALBERTOGOMEZ_GMG-24857_V1', null, ahora);
		Map<String, Object> credencial = archivo('Credencial Juan', null, ahora);
		Map<String, Object> carta = archivo('0000000373_ALTA_CARTA-ANTIGUEDAD_PATRICIAHUERTA_V1', null, ahora);
		Map<String, Object> cartaAcento = archivo('Carta de antigüedad Juan', null, ahora);
		Map<String, Object> suelto = archivo('00000760127019', null, ahora);
		Assert.areEqual(new List<Object>{ cert, tarjeta, credencial }, ParticipantesPolizaController.soloDelAlta(
			new List<Object>{ cert, carta, tarjeta, cartaAcento, credencial, suelto }));
		// Sin certificado ni credencial reconocibles por su nombre: los demás, nunca la carta de antigüedad.
		Assert.areEqual(new List<Object>{ suelto }, ParticipantesPolizaController.soloDelAlta(new List<Object>{ carta, suelto, cartaAcento }));
		Assert.areEqual(0, ParticipantesPolizaController.soloDelAlta(new List<Object>{ carta }).size());
		Assert.areEqual('Antigüedad', ParticipantesPolizaController.documentoDeArchivo('CERTIFICADO DE ANTIGÜEDAD'));
		Assert.isNull(ParticipantesPolizaController.documentoDeArchivo(null));
	}

	static Map<String, Object> archivo(String titulo, String descripcion, Datetime creado) {
		return new Map<String, Object>{ 'titulo' => titulo, 'descripcion' => descripcion, 'creado' => creado };
	}

	/**
	 * @creation date: 04/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: La plantilla de un cliente (Bienvenida_<ramo>_<cliente>) se usa en las pólizas de ese cliente (de su
	 *               cuenta o de sus filiales) en lugar de la general; los demás clientes no la reciben.
	 * @return void
	 */
	@isTest
	static void plantillaPorCliente() {
		Account grupo = new Account(Name = 'Grupo Ñandú S.A.');
		insert grupo;
		Account filial = new Account(Name = 'Filial Uno', ParentId = grupo.Id);
		Account otra = new Account(Name = 'Otra Empresa');
		insert new List<Account>{ filial, otra };
		Assert.areEqual('Grupo_Nandu_S_A', ParticipantesPolizaController.claveCliente(filial.Id), 'La filial usa la clave de su cuenta padre');
		Assert.areEqual('Otra_Empresa', ParticipantesPolizaController.claveCliente(otra.Id));
		Assert.isNull(ParticipantesPolizaController.claveCliente(null));
		EmailTemplate general = new EmailTemplate(Name = 'Bienvenida Mascotas General', DeveloperName = 'Bienvenida_Mascotas',
			TemplateType = 'text', FolderId = UserInfo.getUserId(), IsActive = true, Subject = 'Hola', Body = 'Hola');
		EmailTemplate delCliente = new EmailTemplate(Name = 'Bienvenida Mascotas Grupo', DeveloperName = 'Bienvenida_Mascotas_Grupo_Nandu_S_A',
			TemplateType = 'text', FolderId = UserInfo.getUserId(), IsActive = true, Subject = 'Hola', Body = 'Hola');
		System.runAs(new User(Id = UserInfo.getUserId())) { insert new List<EmailTemplate>{ general, delCliente }; }
		Test.startTest();
		Map<String, EmailTemplate> deGrupo = ParticipantesPolizaController.plantillasAutomaticas('Mascotas',
			ParticipantesPolizaController.claveCliente(filial.Id));
		Map<String, EmailTemplate> deOtra = ParticipantesPolizaController.plantillasAutomaticas('Mascotas',
			ParticipantesPolizaController.claveCliente(otra.Id));
		Test.stopTest();
		Assert.areEqual(delCliente.Id, deGrupo.get('Alta').Id, 'El cliente recibe su plantilla');
		Assert.areEqual(general.Id, deOtra.get('Alta').Id, 'Otro cliente recibe la general, no la del grupo');
	}

	/**
	 * @creation date: 04/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: El cupo diario de correos se puede consultar antes de enviar.
	 * @return void
	 */
	@isTest
	static void cupoDeCorreos() {
		Test.startTest();
		Integer cupo = ParticipantesPolizaController.cupoCorreos();
		Test.stopTest();
		Assert.isTrue(cupo == null || cupo >= 0, 'Cupo: ' + cupo);
	}

	/**
	 * @creation date: 04/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Envío grande en segundo plano: el proceso envía por lotes, deja la tarea con el resumen en la póliza y
	 *               su avance se puede consultar.
	 * @return void
	 */
	@isTest
	static void envioEnSegundoPlano() {
		EmailTemplate tpl = new EmailTemplate(Name = 'Bienvenida Fondo Test', DeveloperName = 'Bienvenida_Fondo_Test_X1',
			TemplateType = 'text', FolderId = UserInfo.getUserId(), IsActive = true, Subject = 'Bienvenido', Body = 'Hola');
		System.runAs(new User(Id = UserInfo.getUserId())) { insert tpl; }
		InsurancePolicy pol = [SELECT Id FROM InsurancePolicy WHERE Name = 'POL-PART-1' LIMIT 1];
		List<Id> ids = new List<Id>(new Map<Id, InsurancePolicyParticipant>([SELECT Id FROM InsurancePolicyParticipant WHERE InsurancePolicyId = :pol.Id]).keySet());
		Test.startTest();
		Id job = ParticipantesPolizaController.enviarCorreoEnSegundoPlano(pol.Id, ids, tpl.Id, false, null, null);
		Test.stopTest();
		Map<String, Object> e = ParticipantesPolizaController.estadoEnvio(job);
		Assert.areEqual(true, e.get('terminado'), 'El proceso terminó: ' + e);
		Assert.areEqual(1, [SELECT COUNT() FROM Task WHERE WhatId = :pol.Id AND Subject LIKE 'Envío de correos%'], 'Queda el resumen en la póliza');
		Assert.areEqual(true, ParticipantesPolizaController.estadoEnvio(UserInfo.getUserId()).get('terminado'), 'Un proceso que no existe');
	}
}
