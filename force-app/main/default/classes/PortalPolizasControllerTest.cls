/**
 * @creation date: 14/11/2026
 * @author: Sergio Uribe Toledo - Volestra
 * @description: Pruebas unitarias de PortalPolizasController.
 */
@isTest
private class PortalPolizasControllerTest {

	/**
	 * @creation date: 14/11/2026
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
		InsurancePolicy p = new InsurancePolicy(Name = numero, NameInsuredId = cuenta, Status = 'Inicial',
			Moneda__c = 'MXN', PremiumAmount = 1000, PaymentDueDate = Date.today().addDays(30), SourceOpportunityId = opp.Id,
			EffectiveDate = Datetime.now().addDays(-10), ExpirationDate = Datetime.now().addDays(355));
		for (Schema.PicklistEntry pe : InsurancePolicy.PremiumFrequency.getDescribe().getPicklistValues()) {
			if (pe.isActive()) { p.PremiumFrequency = pe.getValue(); break; }
		}
		return p;
	}

	/**
	 * @creation date: 14/11/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: El usuario ve las pólizas donde su cuenta es titular y donde su contacto es participante,
	 * y no ve las de otra cuenta; el detalle solo se entrega para sus pólizas.
	 * @return void
	 */
	@isTest
	static void testSoloVeSusPolizas() {
		Account mia = new Account(Name = 'Cliente Portal');
		Account otra = new Account(Name = 'Otro Cliente');
		insert new List<Account>{ mia, otra };
		Contact yo = new Contact(LastName = 'Portal', AccountId = mia.Id);
		insert yo;

		InsurancePolicy titular = poliza(mia.Id, 'PORTAL-001');
		InsurancePolicy colectiva = poliza(otra.Id, 'PORTAL-002');
		InsurancePolicy ajena = poliza(otra.Id, 'PORTAL-003');
		insert new List<InsurancePolicy>{ titular, colectiva, ajena };
		insert new InsurancePolicyParticipant(InsurancePolicyId = colectiva.Id, PrimaryParticipantContactId = yo.Id,
			IsActiveParticipant = true, Role = InsurancePolicyParticipant.Role.getDescribe().getPicklistValues()[0].getValue());

		ContentVersion cv = new ContentVersion(Title = 'Caratula', PathOnClient = 'caratula.pdf',
			VersionData = Blob.valueOf('pdf'));
		insert cv;
		Id docId = [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :cv.Id].ContentDocumentId;
		insert new ContentDocumentLink(ContentDocumentId = docId, LinkedEntityId = titular.Id,
			ShareType = 'V', Visibility = 'AllUsers');

		PortalPolizasController.cuentaPrueba = mia.Id;
		PortalPolizasController.contactoPrueba = yo.Id;

		Test.startTest();
		List<PortalPolizasController.Poliza> lista = PortalPolizasController.misPolizas(null);
		PortalPolizasController.Detalle d = PortalPolizasController.detallePoliza(titular.Id, null);
		Boolean bloqueada = false;
		try {
			PortalPolizasController.detallePoliza(ajena.Id, null);
		} catch (AuraHandledException e) {
			bloqueada = true;
		}
		PortalPolizasController.Archivo archivo = PortalPolizasController.descargarDocumento(titular.Id, docId, null);
		Boolean archivoBloqueado = false;
		try {
			// El archivo no está ligado a la póliza colectiva aunque esa póliza sí sea del usuario.
			PortalPolizasController.descargarDocumento(colectiva.Id, docId, null);
		} catch (AuraHandledException e) {
			archivoBloqueado = true;
		}
		Test.stopTest();

		System.assertEquals('Caratula.pdf', archivo.nombre);
		System.assertEquals(EncodingUtil.base64Encode(Blob.valueOf('pdf')), archivo.base64);
		System.assert(archivoBloqueado, 'Solo entrega archivos ligados a la póliza indicada');

		Set<String> numeros = new Set<String>();
		for (PortalPolizasController.Poliza p : lista) { numeros.add(p.numero); }
		System.assertEquals(new Set<String>{ 'PORTAL-001', 'PORTAL-002' }, numeros);
		System.assertEquals('Titular', d.poliza.miRol);
		System.assertEquals(1, d.documentos.size());
		System.assertEquals('Caratula', d.documentos[0].titulo);
		System.assert(bloqueada, 'No debe entregar el detalle de una póliza ajena');
	}

	/**
	 * @creation date: 14/11/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Un usuario sin cuenta ni contacto (interno) no ve pólizas.
	 * @return void
	 */
	@isTest
	static void testSinCuentaNoVeNada() {
		Test.startTest();
		System.assertEquals(0, PortalPolizasController.misPolizas(null).size());
		Test.stopTest();
	}

	/**
	 * @creation date: 14/11/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Con el permiso, el administrador busca una cuenta y ve sus pólizas; sin el permiso se rechaza.
	 * @return void
	 */
	@isTest
	static void testVistaPrevia() {
		Account cliente = new Account(Name = 'Cliente Vista Previa');
		insert cliente;
		InsurancePolicy p = poliza(cliente.Id, 'PREVIA-001');
		insert p;

		Test.startTest();
		PortalPolizasController.permisoVistaPreviaPrueba = true;
		Boolean puede = PortalPolizasController.puedeVistaPrevia();
		List<PortalPolizasController.Cuenta> cuentas = PortalPolizasController.buscarCuentas('Vista Previa');
		List<PortalPolizasController.Poliza> lista = PortalPolizasController.misPolizas(cliente.Id);
		PortalPolizasController.Detalle d = PortalPolizasController.detallePoliza(p.Id, cliente.Id);
		Integer cortas = PortalPolizasController.buscarCuentas('V').size();

		PortalPolizasController.permisoVistaPreviaPrueba = false;
		Boolean rechazada = false;
		try {
			PortalPolizasController.misPolizas(cliente.Id);
		} catch (AuraHandledException e) {
			rechazada = true;
		}
		Boolean busquedaRechazada = false;
		try {
			PortalPolizasController.buscarCuentas('Vista');
		} catch (AuraHandledException e) {
			busquedaRechazada = true;
		}
		Test.stopTest();

		System.assert(puede);
		System.assertEquals(1, cuentas.size());
		System.assertEquals(cliente.Id, cuentas[0].id);
		System.assertEquals(1, cuentas[0].polizas);
		System.assertEquals(1, lista.size());
		System.assertEquals('PREVIA-001', d.poliza.numero);
		System.assertEquals(0, cortas);
		System.assert(rechazada, 'Sin permiso no se puede simular otra cuenta');
		System.assert(busquedaRechazada, 'Sin permiso no se pueden buscar cuentas');
	}

	/**
	 * @creation date: 02/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: La cuenta padre de un grupo ve como contratante las pólizas de sus filiales (hijas y nietas),
	 * pero una filial no ve las de su cuenta padre ni las de sus hermanas, y nadie ve las de una cuenta ajena. En la
	 * vista previa el grupo aparece aunque solo sus filiales tengan pólizas.
	 * @return void
	 */
	@isTest
	static void testGrupoDeCuentas() {
		Account grupo = new Account(Name = 'Grupo Corporativo Prueba');
		Account ajena = new Account(Name = 'Cuenta Ajena Prueba');
		insert new List<Account>{ grupo, ajena };
		Account filialA = new Account(Name = 'Filial A Prueba', ParentId = grupo.Id);
		Account filialB = new Account(Name = 'Filial B Prueba', ParentId = grupo.Id);
		insert new List<Account>{ filialA, filialB };
		Account nieta = new Account(Name = 'Nieta Prueba', ParentId = filialA.Id);
		insert nieta;

		InsurancePolicy pA = poliza(filialA.Id, 'GRUPO-A');
		InsurancePolicy pB = poliza(filialB.Id, 'GRUPO-B');
		InsurancePolicy pNieta = poliza(nieta.Id, 'GRUPO-N');
		InsurancePolicy pAjena = poliza(ajena.Id, 'GRUPO-X');
		insert new List<InsurancePolicy>{ pA, pB, pNieta, pAjena };

		Test.startTest();
		PortalPolizasController.cuentaPrueba = grupo.Id;
		Map<Id, String> delGrupo = PortalPolizasController.polizasDelUsuario(null);
		PortalPolizasController.Detalle d = PortalPolizasController.detallePoliza(pB.Id, null);
		PortalPolizasController.cuentaPrueba = filialA.Id;
		Map<Id, String> deFilial = PortalPolizasController.polizasDelUsuario(null);
		PortalPolizasController.permisoVistaPreviaPrueba = true;
		List<PortalPolizasController.Cuenta> cuentas = PortalPolizasController.buscarCuentas('Grupo Corporativo');
		Test.stopTest();

		System.assertEquals(new Set<Id>{ pA.Id, pB.Id, pNieta.Id }, delGrupo.keySet(), 'El grupo ve las pólizas de sus filiales');
		System.assertEquals('Titular', delGrupo.get(pA.Id));
		System.assertEquals('GRUPO-B', d.poliza.numero);
		System.assertEquals(new Set<Id>{ pA.Id, pNieta.Id }, deFilial.keySet(), 'La filial no ve las del padre ni las de su hermana');
		System.assertEquals(1, cuentas.size());
		System.assertEquals(grupo.Id, cuentas[0].id);
		System.assertEquals(2, cuentas[0].polizas, 'Suma las pólizas de sus filiales directas');
	}


	/**
	 * @creation date: 15/11/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: El Dashboard suma lo pendiente y lo vencido de las cuotas del usuario, sin contar la cuota
	 * reemplazada por un recibo nuevo, y pone el pago del mes en la gráfica.
	 * @return void
	 */
	@isTest
	static void testDashboard() {
		Account mia = new Account(Name = 'Cliente Dashboard');
		insert mia;
		InsurancePolicy p = poliza(mia.Id, 'DASH-001');
		insert p;
		// La org genera cuotas al crear la póliza: se quitan para controlar las de la prueba.
		delete [SELECT Id FROM PaymentPlanInstallment__c WHERE paymentPlan__r.insurancePolicy__c = :p.Id];
		PaymentPlan__c plan = new PaymentPlan__c(insurancePolicy__c = p.Id, planStatus__c = 'Cancelado',
			premiumFrequency__c = 'Mensual', expectedTotalAmount__c = 1200, firstDueDate__c = Date.today());
		insert plan;
		PaymentPlanInstallment__c vieja = new PaymentPlanInstallment__c(paymentPlan__c = plan.Id, sequenceNumber__c = 1,
			dueDate__c = Date.today().addDays(-20), expectedAmount__c = 300, installmentStatus__c = 'Vencido');
		insert vieja;
		insert new List<PaymentPlanInstallment__c>{
			new PaymentPlanInstallment__c(paymentPlan__c = plan.Id, sequenceNumber__c = 1, dueDate__c = Date.today().addDays(-20),
				expectedAmount__c = 300, installmentStatus__c = 'Vencido', replacesInstallment__c = vieja.Id),
			new PaymentPlanInstallment__c(paymentPlan__c = plan.Id, sequenceNumber__c = 2,
				dueDate__c = Date.today().toStartOfMonth().addMonths(1).addDays(4), expectedAmount__c = 500,
				installmentStatus__c = 'Pendiente'),
			new PaymentPlanInstallment__c(paymentPlan__c = plan.Id, sequenceNumber__c = 3, dueDate__c = Date.today(),
				expectedAmount__c = 200, installmentStatus__c = 'Cancelado'),
			// Vence después del fin de vigencia: no se cuenta.
			new PaymentPlanInstallment__c(paymentPlan__c = plan.Id, sequenceNumber__c = 4, dueDate__c = Date.today().addDays(400),
				expectedAmount__c = 1000, installmentStatus__c = 'Pendiente')
		};
		PortalPolizasController.cuentaPrueba = mia.Id;

		Test.startTest();
		PortalPolizasController.Dashboard d = PortalPolizasController.dashboard(null);
		Test.stopTest();

		System.assertEquals(1, d.polizas.size(), 'Una póliza');
		System.assertEquals(800, d.totalPendiente, 'Pendiente sin la cuota reemplazada, la cancelada ni la de después de la vigencia');
		System.assertEquals(300, d.totalVencido, 'Vencido');
		System.assertEquals(1, d.cuotasVencidas, 'Una cuota vencida');
		System.assertEquals(6, d.pagosPorMes.size(), 'Seis meses');
		System.assertEquals(500, d.pagosPorMes[1].monto, 'El pago del mes siguiente');
		System.assertEquals(2, d.proximasCuotas.size(), 'Cuotas por pagar');
		System.assertEquals(12, d.pagadoPorMes.size(), 'Doce meses de historial');
		System.assertNotEquals(null, d.bienes.get('personas'), 'Cuenta los bienes');
	}

	/**
	 * @creation date: 15/11/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: El Dashboard trae los endosos de la póliza con su descripción y los movimientos del contratante.
	 * @return void
	 */
	@isTest
	static void testDashboardEndososYMovimientos() {
		Account mia = new Account(Name = 'Cliente Endosos');
		insert mia;
		InsurancePolicy p = poliza(mia.Id, 'DASH-002');
		insert p;
		insert new List<InsurancePolicyTransaction>{
			new InsurancePolicyTransaction(InsurancePolicyId = p.Id, Name = 'Endoso A0002 - Alta de ubicación - DASH-002',
				TransactionNumber = 'A0002', Category = 'Endorsement', EffectiveFromDate = Date.today().addDays(-3),
				TransactionAmount = 1500),
			new InsurancePolicyTransaction(InsurancePolicyId = p.Id, Name = 'Endoso D0001 - Baja de ubicación - DASH-002',
				TransactionNumber = 'D0001', Category = 'Endorsement', EffectiveFromDate = Date.today().addDays(-3),
				TransactionAmount = -400)
		};
		insert new Movimiento_Poliza__c(Poliza__c = p.Id, Tipo__c = 'Alta', Asegurado__c = 'Calle Uno 100',
			Fecha_Movimiento__c = Date.today().addDays(-3), Numero_Endoso__c = 'A0002');
		PortalPolizasController.cuentaPrueba = mia.Id;

		Test.startTest();
		PortalPolizasController.Dashboard d = PortalPolizasController.dashboard(null);
		Test.stopTest();

		System.assertEquals(2, d.endosos.size(), 'Dos endosos');
		Boolean conDescripcion = false;
		for (PortalPolizasController.EndosoDashboard e : d.endosos) {
			if (e.numero == 'A0002') { conDescripcion = e.descripcion == 'Alta de ubicación'; }
		}
		System.assert(conDescripcion, 'Descripción sin número ni póliza');
		// Por mes: la alta en su mes y la prima cobrada y devuelta de los endosos.
		System.assertEquals(12, d.movimientosPorMes.size(), 'Doce meses de movimientos');
		Integer altas = 0;
		for (PortalPolizasController.MovimientosMes m : d.movimientosPorMes) { altas += m.altas; }
		System.assertEquals(1, altas, 'La alta en su mes');
		Decimal cargos = 0;
		Decimal devoluciones = 0;
		for (PortalPolizasController.PrimaMes m : d.primasPorMes) { cargos += m.cargos; devoluciones += m.devoluciones; }
		System.assertEquals(1500, cargos, 'Prima cobrada');
		System.assertEquals(400, devoluciones, 'Prima devuelta');
		System.assertEquals(1, d.movimientos.size(), 'Un movimiento');
		System.assertEquals(1, d.movimientosAnio.get('Alta'), 'Una alta en el año');
	}
}
