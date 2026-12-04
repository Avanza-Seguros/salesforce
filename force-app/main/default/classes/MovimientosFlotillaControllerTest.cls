/**
 * @creation date: 31/10/2026
 * @author: Sergio Uribe Toledo - Volestra
 * @description: Pruebas de MovimientosFlotillaController: endosos de una flotilla (baja con motivo, cambio, alta y
 *               reingreso de un vehículo), comparación de un archivo de la aseguradora, renovación (censo desde la
 *               póliza anterior y movimientos sobre el censo) y validaciones.
 */
@isTest
private class MovimientosFlotillaControllerTest {

	static final String SERIE_1 = '3N1CN7AD5KL800001';
	static final String SERIE_2 = '3N1CN7AD5KL800002';
	static final String SERIE_3 = '3N1CN7AD5KL800003';
	static final String SERIE_4 = '3N1CN7AD5KL800004';

	/**
	 * @creation date: 31/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Empresa, póliza de flotilla con 3 vehículos (que vence hoy) y oportunidad de renovación.
	 * @return void
	 */
	@testSetup
	static void setup() {
		Account acc = new Account(Name = 'Empresa Flotilla Test', AnnualRevenue = 100);
		insert acc;
		String etapa = 'Prospecting';
		for (OpportunityStage s : [
			SELECT MasterLabel FROM OpportunityStage WHERE IsActive = true AND IsClosed = false ORDER BY SortOrder LIMIT 1
		]) { etapa = s.MasterLabel; }
		List<Agente__c> agentes = [SELECT Id FROM Agente__c LIMIT 1];
		if (agentes.isEmpty()) {
			Agente__c ag = new Agente__c(Name = 'Agente Flotilla Test', Status__c = 'Nuevo', Estado_Civil__c = 'Casado');
			insert ag;
			agentes.add(ag);
		}
		Opportunity opp = new Opportunity(Name = 'Opp Renovacion Flotilla', AccountId = acc.Id, StageName = etapa,
			CloseDate = Date.today().addDays(30), Agente_Relacionado__c = agentes[0].Id);
		opp.put('Ramo__c', 'Automoviles');
		opp.put('Tipo_Contratacion__c', 'Colectiva');
		insert opp;
		Datetime inicio = Datetime.now().addDays(-365);
		InsurancePolicy pol = new InsurancePolicy(Moneda__c = 'MXN', Name = 'POL-FLOT-1', NameInsuredId = acc.Id, Status = 'Inicial', PremiumAmount = 30000,
			PaymentDueDate = Date.today().addDays(30), EffectiveDate = inicio, ExpirationDate = inicio.addDays(365));
		pol.put('Ramo__c', 'Automoviles');
		for (Schema.PicklistEntry pe : InsurancePolicy.PremiumFrequency.getDescribe().getPicklistValues()) {
			if (pe.isActive()) { pol.PremiumFrequency = pe.getValue(); break; }
		}
		insert pol;
		PolicyController.guardarVehiculosDesdePdf(pol.Id, acc.Id, null, new List<Object>{
			vehiculo(1, SERIE_1, 'NISSAN VERSA SENSE', 'ABC1234', 9000),
			vehiculo(2, SERIE_2, 'NISSAN NP300 DOBLE CABINA', 'ABC5678', 11000),
			vehiculo(3, SERIE_3, 'CHEVROLET AVEO LS', 'XYZ9999', 10000)
		});
	}

	static Map<String, Object> vehiculo(Integer inciso, String serie, String descripcion, String placas, Decimal prima) {
		return new Map<String, Object>{ 'inciso' => inciso, 'serie' => serie, 'descripcion' => descripcion, 'anio' => 2022,
			'placas' => placas, 'uso' => 'Particular', 'primaTotal' => prima };
	}

	static InsurancePolicy poliza() {
		return [SELECT Id, NameInsuredId FROM InsurancePolicy WHERE Name = 'POL-FLOT-1' LIMIT 1];
	}

	static Id inciso(Id policyId, String serie) {
		return [SELECT Id FROM Inciso_Flotilla__c WHERE Poliza__c = :policyId AND Serie__c = :serie LIMIT 1].Id;
	}

	static String motivo() {
		return Inciso_Flotilla__c.Motivo_Baja__c.getDescribe().getPicklistValues()[0].getValue();
	}

	static Map<String, Object> mov(String tipo, Id id, Map<String, Object> datos, Date fecha) {
		Map<String, Object> m = new Map<String, Object>{ 'tipo' => tipo, 'fecha' => String.valueOf(fecha), 'endoso' => 'END-V1' };
		if (id != null) { m.put('id', id); }
		if (datos != null) { m.put('datos', datos); }
		if (tipo == 'baja') { m.put('motivo', motivo()); }
		return m;
	}

	/**
	 * @creation date: 31/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Endoso: baja (inciso con fecha y motivo, bien de póliza inactivo), cambio de placas y prima, alta de
	 *               un vehículo nuevo y reingreso del que se dio de baja.
	 * @return void
	 */
	@isTest
	static void testEndososPoliza() {
		InsurancePolicy pol = poliza();
		Date hoy = Date.today();
		Id inc1 = inciso(pol.Id, SERIE_1);
		Id inc2 = inciso(pol.Id, SERIE_2);
		Test.startTest();
		Map<String, Object> r = MovimientosFlotillaController.aplicar(pol.Id, JSON.serialize(new List<Object>{
			mov('baja', inc1, null, hoy),
			mov('cambio', inc2, new Map<String, Object>{ 'placas' => 'NEW 0001', 'prima' => 12500 }, hoy),
			mov('alta', null, new Map<String, Object>{ 'serie' => SERIE_4, 'descripcion' => 'TOYOTA HILUX', 'modelo' => 2024,
				'placas' => 'HIL0001', 'valor' => 550000, 'paquete' => 'Amplia', 'prima' => 15000 }, hoy)
		}));
		Test.stopTest();
		System.assertEquals(1, r.get('altas'));
		System.assertEquals(1, r.get('bajas'));
		System.assertEquals(1, r.get('cambios'));

		Inciso_Flotilla__c b = [SELECT Fecha_Baja__c, Motivo_Baja__c, Vehiculo__c FROM Inciso_Flotilla__c WHERE Id = :inc1];
		System.assertEquals(hoy, b.Fecha_Baja__c);
		System.assertEquals(motivo(), b.Motivo_Baja__c);
		InsurancePolicyAsset a = [SELECT IsActive, EffectiveToDate, Fecha_Baja__c, Motivo_Baja__c FROM InsurancePolicyAsset
			WHERE InsurancePolicyId = :pol.Id AND CustomerPropertyId = :b.Vehiculo__c];
		System.assertEquals(false, a.IsActive);
		System.assertEquals(hoy, a.EffectiveToDate);
		System.assertEquals(hoy, a.Fecha_Baja__c, 'El bien de póliza guarda la fecha de baja');
		System.assertNotEquals(null, a.Motivo_Baja__c, 'El bien de póliza guarda el motivo de baja');
		System.assertEquals(MovimientosFlotillaController.motivoBien(motivo()), a.Motivo_Baja__c);
		System.assertEquals(null, MovimientosFlotillaController.motivoBien(null));
		System.assertEquals('Otro', MovimientosFlotillaController.motivoBien('no existe'));

		Inciso_Flotilla__c c = [SELECT Placas__c, Prima__c, Vehiculo__c FROM Inciso_Flotilla__c WHERE Id = :inc2];
		System.assertEquals('NEW0001', c.Placas__c);
		System.assertEquals(12500, c.Prima__c);
		System.assertEquals('NEW0001', [SELECT RegistrationNumber FROM CustomerProperty WHERE Id = :c.Vehiculo__c].RegistrationNumber);

		Inciso_Flotilla__c n = [SELECT Numero_Inciso__c, Fecha_Alta__c, Valor__c, Paquete__c, Vehiculo__c FROM Inciso_Flotilla__c
			WHERE Poliza__c = :pol.Id AND Serie__c = :SERIE_4];
		System.assertEquals(4, n.Numero_Inciso__c);
		System.assertEquals(hoy, n.Fecha_Alta__c);
		System.assertEquals(550000, n.Valor__c);
		System.assertEquals(hoy, [SELECT EffectiveFromDate FROM InsurancePolicyAsset WHERE InsurancePolicyId = :pol.Id AND CustomerPropertyId = :n.Vehiculo__c].EffectiveFromDate);
		System.assertEquals(3, [SELECT COUNT() FROM Movimiento_Poliza__c WHERE Poliza__c = :pol.Id AND Inciso__c != null]);

		// Reingreso del vehículo dado de baja (misma serie).
		MovimientosFlotillaController.aplicar(pol.Id, JSON.serialize(new List<Object>{
			mov('alta', null, new Map<String, Object>{ 'serie' => SERIE_1, 'prima' => 9500 }, hoy)
		}));
		b = [SELECT Fecha_Baja__c, Fecha_Alta__c, Prima__c FROM Inciso_Flotilla__c WHERE Id = :inc1];
		System.assertEquals(null, b.Fecha_Baja__c);
		System.assertEquals(9500, b.Prima__c);
		InsurancePolicyAsset reingreso = [SELECT IsActive, Fecha_Baja__c, Motivo_Baja__c FROM InsurancePolicyAsset WHERE Id = :a.Id];
		System.assertEquals(true, reingreso.IsActive);
		System.assertEquals(null, reingreso.Fecha_Baja__c, 'Al reingresar se limpia la baja');
		System.assertEquals(null, reingreso.Motivo_Baja__c);

		Map<String, Object> d = MovimientosFlotillaController.getDatos(pol.Id);
		System.assertEquals(true, d.get('aplica'));
		System.assertEquals(4, ((List<Object>) d.get('vehiculos')).size());
		System.assertEquals(4, ((List<Object>) d.get('movimientos')).size());
		System.assertEquals(true, MovimientosColectivoController.getDatos(pol.Id).get('flotilla'));
	}

	/**
	 * @creation date: 31/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Archivo de la aseguradora contra la póliza: reconoce por serie o por placas, propone alta, baja y cambio.
	 * @return void
	 */
	@isTest
	static void testCompararArchivo() {
		InsurancePolicy pol = poliza();
		List<Object> archivo = new List<Object>{
			// Mismo vehículo, prima nueva.
			new Map<String, Object>{ 'inciso' => 1, 'serie' => SERIE_1.toLowerCase(), 'descripcion' => 'nissan versa sense', 'prima' => 9900, 'tipoVehiculo' => 'Automóviles' },
			// Sin serie: se reconoce por placas y no cambia nada.
			new Map<String, Object>{ 'placas' => 'abc 5678', 'descripcion' => 'NISSAN NP300 DOBLE CABINA' },
			// Nuevo.
			new Map<String, Object>{ 'serie' => SERIE_4, 'descripcion' => 'TOYOTA HILUX', 'modelo' => 2024 }
		};
		Map<String, Object> r = MovimientosFlotillaController.compararArchivo(pol.Id, JSON.serialize(archivo), true);
		System.assertEquals(1, ((List<Object>) r.get('altas')).size());
		System.assertEquals(1, ((List<Object>) r.get('cambios')).size());
		System.assertEquals(1, ((List<Object>) r.get('bajas')).size(), 'El AVEO no viene en el censo completo');
		System.assertEquals(true, ((Map<String, Object>) ((List<Object>) r.get('bajas'))[0]).get('faltante'), 'Se propone desmarcada');
		System.assertEquals(1, r.get('sinCambios'));
		Map<String, Object> c = (Map<String, Object>) ((List<Object>) r.get('cambios'))[0];
		System.assertEquals(1, ((List<Object>) c.get('diferencias')).size(), 'Solo la prima: el tipo de vehículo no cuenta');
		// Solo movimientos: no propone bajas.
		r = MovimientosFlotillaController.compararArchivo(pol.Id, JSON.serialize(archivo), false);
		System.assertEquals(0, ((List<Object>) r.get('bajas')).size());
	}

	/**
	 * @creation date: 14/11/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Archivo de movimientos con un vehículo que ya está igual en la póliza y otro repetido en el mismo
	 *               archivo: ninguno se propone como alta y los dos se avisan como duplicados.
	 * @return void
	 */
	@isTest
	static void testCompararArchivoDuplicados() {
		InsurancePolicy pol = poliza();
		Inciso_Flotilla__c ya = [SELECT Numero_Inciso__c, Serie__c, Descripcion__c, Modelo__c, Placas__c, Prima__c FROM Inciso_Flotilla__c
			WHERE Id = :inciso(pol.Id, SERIE_1)];
		List<Object> archivo = new List<Object>{
			// Ya está en la póliza con los mismos datos.
			new Map<String, Object>{ 'serie' => ya.Serie__c },
			// Nuevo, pero viene dos veces.
			new Map<String, Object>{ 'serie' => SERIE_4, 'descripcion' => 'TOYOTA HILUX', 'modelo' => 2024 },
			new Map<String, Object>{ 'serie' => SERIE_4.toLowerCase(), 'descripcion' => 'TOYOTA HILUX', 'modelo' => 2024 }
		};
		Map<String, Object> r = MovimientosFlotillaController.compararArchivo(pol.Id, JSON.serialize(archivo), false);
		System.assertEquals(1, ((List<Object>) r.get('altas')).size(), 'La serie repetida se toma una sola vez');
		List<Object> dups = (List<Object>) r.get('duplicados');
		System.assertEquals(2, dups.size());
		Map<String, Object> d0 = (Map<String, Object>) dups[0];
		Map<String, Object> d1 = (Map<String, Object>) dups[1];
		System.assertEquals(false, d0.get('repetidoEnArchivo'), 'El primero ya está en la póliza');
		System.assertEquals(true, d1.get('repetidoEnArchivo'));
		System.assertEquals(3, d1.get('fila'));
		System.assertEquals(2, d1.get('filaOriginal'));
		// Censo completo: los que ya están son esperados y no se avisan; el repetido sí.
		r = MovimientosFlotillaController.compararArchivo(pol.Id, JSON.serialize(archivo), true);
		System.assertEquals(1, ((List<Object>) r.get('duplicados')).size());
	}

	/**
	 * @creation date: 14/11/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Endoso de la póliza (transacción de FSC): número, fecha y prima de la aseguradora, un detalle por
	 *               vehículo ligado a su bien, movimientos ligados; el mismo número completa el endoso y, al cerrar
	 *               todos sus movimientos, pasa a Aprobado.
	 * @return void
	 */
	@isTest
	static void testEndosoComoTransaccion() {
		MovimientosFlotillaController.conTramiteEnPrueba = true;
		InsurancePolicy pol = poliza();
		Date hoy = Date.today();
		Id inc2 = inciso(pol.Id, SERIE_2);
		Map<String, Object> primero = mov('cambio', inc2, new Map<String, Object>{ 'prima' => 12500 }, hoy);
		primero.put('endoso', 'END-77');
		Test.startTest();
		Map<String, Object> r = MovimientosFlotillaController.aplicar(pol.Id, JSON.serialize(new Map<String, Object>{
			'movimientos' => new List<Object>{ primero },
			'endoso' => new Map<String, Object>{ 'primaNeta' => 1000, 'derechos' => 50, 'iva' => 168 }
		}));
		Id transId = (Id) r.get('transaccionId');
		System.assertNotEquals(null, transId, 'Se registra el endoso');
		// Mismo número de endoso: se completa el mismo endoso (alta de otro vehículo).
		Map<String, Object> segundo = mov('alta', null, new Map<String, Object>{ 'serie' => SERIE_4, 'descripcion' => 'TOYOTA HILUX',
			'modelo' => 2024, 'prima' => 15000 }, hoy);
		segundo.put('endoso', 'END-77');
		Map<String, Object> r2 = MovimientosFlotillaController.aplicar(pol.Id, JSON.serialize(new Map<String, Object>{
			'movimientos' => new List<Object>{ segundo }, 'endoso' => null }));
		Test.stopTest();
		System.assertEquals(transId, r2.get('transaccionId'), 'El mismo número completa el endoso');

		InsurancePolicyTransaction t = [SELECT TransactionNumber, Category, Status, TransactionAmount, TransactionFeeAmount,
			TransactionTaxAmount, EffectiveFromDate, PriorTransactionId FROM InsurancePolicyTransaction WHERE Id = :transId];
		System.assertEquals('END-77', t.TransactionNumber);
		System.assertEquals(1000, t.TransactionAmount, 'Prima neta de la aseguradora');
		System.assertEquals(50, t.TransactionFeeAmount);
		System.assertEquals(168, t.TransactionTaxAmount);
		System.assertEquals(hoy, t.EffectiveFromDate);
		List<InsPolicyTransactionDetail> det = [SELECT Name, ReferenceObjectId, Premium FROM InsPolicyTransactionDetail
			WHERE InsurancePolicyTransactionId = :transId ORDER BY CreatedDate, Id];
		System.assertEquals(2, det.size(), 'Un detalle por vehículo');
		for (InsPolicyTransactionDetail d : det) {
			System.assertNotEquals(null, d.ReferenceObjectId, 'Ligado al bien de la póliza: ' + d.Name);
		}
		System.assertEquals(12500, det[0].Premium);
		List<Movimiento_Poliza__c> movs = [SELECT Id, Transaccion__c FROM Movimiento_Poliza__c WHERE Poliza__c = :pol.Id];
		System.assertEquals(2, movs.size());
		for (Movimiento_Poliza__c m : movs) { System.assertEquals(transId, m.Transaccion__c); }

		// Al cerrar todos sus movimientos el endoso queda aprobado.
		MovimientosColectivoController.cerrarMovimiento(movs[0].Id);
		String pendiente = [SELECT Status FROM InsurancePolicyTransaction WHERE Id = :transId].Status;
		MovimientosColectivoController.cerrarMovimiento(movs[1].Id);
		String aprobado = [SELECT Status FROM InsurancePolicyTransaction WHERE Id = :transId].Status;
		System.assertNotEquals(pendiente, aprobado, 'Cambia al cerrar el último movimiento');
		System.assertEquals('Aprobado', aprobado);
	}

	/**
	 * @creation date: 15/11/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Endoso de la aseguradora sin datos del vehículo que cambiar (ej. cambio de observaciones): el
	 *               cambio sin datos se registra con su número de endoso y queda en la transacción; sin número de
	 *               endoso no es válido.
	 * @return void
	 */
	@isTest
	static void testEndosoSinCambioDeDatos() {
		MovimientosFlotillaController.conTramiteEnPrueba = true;
		InsurancePolicy pol = poliza();
		Id inc2 = inciso(pol.Id, SERIE_2);
		Map<String, Object> m = new Map<String, Object>{ 'tipo' => 'cambio', 'id' => inc2, 'fecha' => String.valueOf(Date.today()),
			'endoso' => '38', 'comentario' => 'CAMBIO DE DATOS: se modifican las observaciones' };
		Test.startTest();
		Map<String, Object> r = MovimientosFlotillaController.aplicar(pol.Id, JSON.serialize(new Map<String, Object>{
			'movimientos' => new List<Object>{ m },
			'endoso' => new Map<String, Object>{ 'primaNeta' => 0, 'derechos' => 0, 'iva' => 0, 'total' => 0 }
		}));
		Boolean error = false;
		m.remove('endoso');
		try {
			MovimientosFlotillaController.aplicar(pol.Id, JSON.serialize(new List<Object>{ m }));
		} catch (AuraHandledException e) {
			error = true;
		}
		Test.stopTest();
		System.assertNotEquals(null, r.get('transaccionId'), 'Se registra el endoso');
		Movimiento_Poliza__c mov = [SELECT Tipo__c, Numero_Endoso__c, Detalle__c, Transaccion__c FROM Movimiento_Poliza__c WHERE Poliza__c = :pol.Id];
		System.assertEquals('38', mov.Numero_Endoso__c);
		System.assertEquals(r.get('transaccionId'), mov.Transaccion__c);
		System.assert(mov.Detalle__c.contains('sin cambio'), mov.Detalle__c);
		System.assert(error, 'Un cambio sin datos ni endoso no es válido');

		// Endosos para la pantalla: el endoso con su prima, su movimiento y sus documentos.
		insert new ContentVersion(Title = 'endoso_38', PathOnClient = 'endoso_38.pdf', VersionData = Blob.valueOf('pdf'),
			FirstPublishLocationId = (Id) r.get('transaccionId'));
		List<Map<String, Object>> endosos = EndosoPoliza.getEndosos(pol.Id);
		System.assertEquals(1, endosos.size());
		System.assertEquals('38', endosos[0].get('numero'));
		System.assertEquals(1, ((List<Object>) endosos[0].get('movimientos')).size());
		System.assertEquals(1, ((List<Object>) endosos[0].get('documentos')).size());
		System.assertEquals(1, endosos[0].get('abiertos'));
		System.assertEquals(0, EndosoPoliza.getEndosos(null).size());
	}

	/**
	 * @creation date: 14/11/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Cada vehículo trae su último movimiento (estado, fecha de movimiento, creación y cierre) y el
	 *               movimiento se puede cerrar una sola vez.
	 * @return void
	 */
	@isTest
	static void testEstadoYCierreDelMovimiento() {
		MovimientosFlotillaController.conTramiteEnPrueba = true;
		InsurancePolicy pol = poliza();
		Id inc2 = inciso(pol.Id, SERIE_2);
		MovimientosFlotillaController.aplicar(pol.Id, JSON.serialize(new List<Object>{
			mov('cambio', inc2, new Map<String, Object>{ 'prima' => 12500 }, Date.today())
		}));
		Map<String, Object> v2;
		for (Object o : (List<Object>) MovimientosFlotillaController.getDatos(pol.Id).get('vehiculos')) {
			Map<String, Object> v = (Map<String, Object>) o;
			System.assertNotEquals(null, v.get('tipoMovimiento'), 'Todo vehículo tiene estado');
			if (v.get('id') == inc2) { v2 = v; }
		}
		System.assertEquals('Cambio', v2.get('tipoMovimiento'));
		System.assertEquals('SOL-0001', v2.get('solicitud'), 'El movimiento queda en la solicitud');
		System.assertEquals(1, ((List<Object>) MovimientosFlotillaController.getDatos(pol.Id).get('solicitudes')).size());
		System.assertEquals(Date.today(), v2.get('fechaMovimiento'));
		System.assertNotEquals(null, v2.get('fechaCreacion'));
		System.assertEquals(null, v2.get('fechaCierre'));
		Test.startTest();
		Datetime cierre = MovimientosColectivoController.cerrarMovimiento((Id) v2.get('movimientoId'));
		System.assertEquals(cierre, MovimientosColectivoController.cerrarMovimiento((Id) v2.get('movimientoId')), 'Cerrar dos veces no cambia la fecha');
		Test.stopTest();
		System.assertEquals(cierre, [SELECT Fecha_Cierre__c FROM Movimiento_Poliza__c WHERE Inciso__c = :inc2].Fecha_Cierre__c);
	}

	/**
	 * @creation date: 31/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Renovación: el censo se llena con los vehículos vigentes de la póliza anterior (sin el dado de
	 *               baja) y sobre él se aplican baja (registrada contra la póliza anterior), cambio y alta.
	 * @return void
	 */
	@isTest
	static void testRenovacion() {
		InsurancePolicy pol = poliza();
		Opportunity opp = [SELECT Id FROM Opportunity WHERE Name = 'Opp Renovacion Flotilla' LIMIT 1];
		MovimientosFlotillaController.aplicar(pol.Id, JSON.serialize(new List<Object>{ mov('baja', inciso(pol.Id, SERIE_3), null, Date.today()) }));

		Map<String, Object> d = MovimientosFlotillaController.getDatos(opp.Id);
		System.assertEquals(pol.Id, d.get('polizaAnteriorId'));
		System.assertEquals(2, d.get('vehiculosAnterior'));
		Test.startTest();
		System.assertEquals(2, MovimientosFlotillaController.traerDePoliza(opp.Id, true));
		Map<String, Id> censo = new Map<String, Id>();
		for (Inciso_Flotilla__c i : [SELECT Id, Serie__c FROM Inciso_Flotilla__c WHERE Oportunidad__c = :opp.Id AND Poliza__c = null]) {
			censo.put(i.Serie__c, i.Id);
		}
		Map<String, Object> r = MovimientosFlotillaController.aplicar(opp.Id, JSON.serialize(new List<Object>{
			mov('baja', censo.get(SERIE_1), null, Date.today()),
			mov('cambio', censo.get(SERIE_2), new Map<String, Object>{ 'valor' => 400000 }, Date.today()),
			mov('alta', null, new Map<String, Object>{ 'serie' => SERIE_4, 'descripcion' => 'TOYOTA HILUX' }, Date.today())
		}));
		Test.stopTest();
		System.assertEquals(1, r.get('bajas'));
		System.assertEquals(1, r.get('cambios'));
		System.assertEquals(1, r.get('altas'));
		System.assertEquals(2, [SELECT COUNT() FROM Inciso_Flotilla__c WHERE Oportunidad__c = :opp.Id AND Poliza__c = null]);
		Movimiento_Poliza__c baja = [SELECT Poliza__c, Inciso__c, Contexto__c FROM Movimiento_Poliza__c WHERE Oportunidad__c = :opp.Id AND Tipo__c = 'Baja'];
		System.assertEquals(pol.Id, baja.Poliza__c);
		System.assertEquals(inciso(pol.Id, SERIE_1), baja.Inciso__c);
		System.assertEquals(400000, [SELECT Valor__c FROM Inciso_Flotilla__c WHERE Id = :censo.get(SERIE_2)].Valor__c);
		System.assertEquals(3, [SELECT Numero_Inciso__c FROM Inciso_Flotilla__c WHERE Oportunidad__c = :opp.Id AND Serie__c = :SERIE_4].Numero_Inciso__c);
	}

	/**
	 * @creation date: 31/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Emisión de la renovación: la póliza nueva toma los vehículos del censo y queda ligada a la anterior.
	 * @return void
	 */
	@isTest
	static void testEmisionRenovacion() {
		InsurancePolicy pol = poliza();
		Opportunity opp = [SELECT Id FROM Opportunity WHERE Name = 'Opp Renovacion Flotilla' LIMIT 1];
		MovimientosFlotillaController.traerDePoliza(opp.Id, true);
		InsurancePolicy nueva = new InsurancePolicy(Moneda__c = 'MXN', Name = 'POL-FLOT-2', NameInsuredId = pol.NameInsuredId, Status = 'Inicial', PremiumAmount = 32000,
			PaymentDueDate = Date.today().addDays(30), EffectiveDate = Datetime.now(), ExpirationDate = Datetime.now().addDays(365), SourceOpportunityId = opp.Id);
		nueva.put('Ramo__c', 'Automoviles');
		for (Schema.PicklistEntry pe : InsurancePolicy.PremiumFrequency.getDescribe().getPicklistValues()) {
			if (pe.isActive()) { nueva.PremiumFrequency = pe.getValue(); break; }
		}
		insert nueva;
		Test.startTest();
		Map<String, Object> r = PolicyController.completarPoliza(nueva.Id, opp.Id);
		Test.stopTest();
		System.assertEquals(3, r.get('vehiculos'), JSON.serialize(r));
		System.assertEquals(pol.Id, [SELECT PriorPolicyId FROM InsurancePolicy WHERE Id = :nueva.Id].PriorPolicyId, 'Póliza anterior');
		System.assertEquals(3, [SELECT COUNT() FROM Inciso_Flotilla__c WHERE Poliza__c = :nueva.Id]);
	}

	/**
	 * @creation date: 31/10/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Validaciones: sin motivo, sin fecha, alta de una serie vigente, baja repetida y alta sin serie en la póliza.
	 * @return void
	 */
	@isTest
	static void testValidaciones() {
		InsurancePolicy pol = poliza();
		Id inc1 = inciso(pol.Id, SERIE_1);
		Map<String, Object> sinMotivo = mov('baja', inc1, null, Date.today());
		sinMotivo.remove('motivo');
		Map<String, Object> sinFecha = mov('baja', inc1, null, Date.today());
		sinFecha.remove('fecha');
		List<List<Object>> casos = new List<List<Object>>{
			new List<Object>{ sinFecha },
			new List<Object>{ mov('alta', null, new Map<String, Object>{ 'serie' => SERIE_2, 'descripcion' => 'X' }, Date.today()) },
			new List<Object>{ mov('alta', null, new Map<String, Object>{ 'descripcion' => 'Sin serie' }, Date.today()) },
			new List<Object>{ mov('baja', inc1, null, Date.today().addYears(-5)) },
			new List<Object>()
		};
		Integer errores = 0;
		for (List<Object> caso : casos) {
			try {
				MovimientosFlotillaController.aplicar(pol.Id, JSON.serialize(caso));
			} catch (AuraHandledException e) {
				errores++;
			}
		}
		System.assertEquals(casos.size(), errores);
		// El motivo de baja es opcional.
		MovimientosFlotillaController.aplicar(pol.Id, JSON.serialize(new List<Object>{ sinMotivo }));
		try {
			MovimientosFlotillaController.aplicar(pol.Id, JSON.serialize(new List<Object>{ mov('baja', inc1, null, Date.today()) }));
			System.assert(false, 'La baja repetida debe fallar');
		} catch (AuraHandledException e) {
			System.assert(e.getMessage().contains('ya está dado de baja'), e.getMessage());
		}
		Opportunity opp = [SELECT Id FROM Opportunity WHERE Name = 'Opp Renovacion Flotilla' LIMIT 1];
		try {
			MovimientosFlotillaController.traerDePoliza(opp.Id, true);
			MovimientosFlotillaController.aplicar(opp.Id, JSON.serialize(new List<Object>{
				mov('alta', null, new Map<String, Object>{ 'serie' => SERIE_2, 'descripcion' => 'Repetido' }, Date.today()) }));
			System.assert(false, 'La serie repetida en el censo debe fallar');
		} catch (AuraHandledException e) {
			System.assert(e.getMessage().contains('ya está en el censo'), e.getMessage());
		}
		System.assertEquals(true, MovimientosFlotillaController.esFlotilla('Automóviles'));
		System.assertEquals(false, MovimientosFlotillaController.esFlotilla('GMM'));
	}

	/**
	 * @creation date: 01/11/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Póliza de autos sin incisos: el vehículo sale del bien ligado a la póliza. Si el contratante es una
	 *               empresa (sin oportunidad) el bien pasa a ser un inciso y se pueden cargar sus vehículos; si es
	 *               individual, solo se consulta.
	 * @return void
	 */
	@isTest
	static void testPolizaIndividual() {
		Account acc = [SELECT Id FROM Account WHERE Name = 'Empresa Flotilla Test' LIMIT 1];
		Datetime inicio = Datetime.now();
		InsurancePolicy pol = new InsurancePolicy(Moneda__c = 'MXN', Name = 'POL-AUTO-IND', NameInsuredId = acc.Id, Status = 'Inicial', PremiumAmount = 10414.71,
			PaymentDueDate = Date.today().addDays(30), EffectiveDate = inicio, ExpirationDate = inicio.addDays(365));
		pol.put('Ramo__c', 'Automoviles');
		for (Schema.PicklistEntry pe : InsurancePolicy.PremiumFrequency.getDescribe().getPicklistValues()) {
			if (pe.isActive()) { pol.PremiumFrequency = pe.getValue(); break; }
		}
		insert pol;
		CustomerProperty cp = new CustomerProperty(PrimaryOwnerId = acc.Id, Make = 'KIA', MakeYear = 2019,
			Description = 'SPORTAGE SXL AWD L4 IMP AUT', Uso__c = 'PRIVADO');
		insert cp;
		insert new InsurancePolicyAsset(InsurancePolicyId = pol.Id, AssetName = 'SPORTAGE SXL', CustomerPropertyId = cp.Id, IsActive = true,
			StandardPremiumAmount = 10414.71, EffectiveFromDate = Date.today());
		insert new InsurancePolicyCoverage(InsurancePolicyId = pol.Id, CoverageName = 'DAÑOS MATERIALES', LimitAmount = 254900);

		Test.startTest();
		Map<String, Object> d = MovimientosFlotillaController.getDatos(pol.Id);
		Test.stopTest();
		System.assertEquals(false, d.get('soloLectura'), 'Empresarial: se cargan sus vehículos');
		System.assertEquals(false, d.get('deBienes'), 'El vehículo de la emisión ya es un inciso');
		System.assertEquals(1, [SELECT COUNT() FROM Inciso_Flotilla__c WHERE Poliza__c = :pol.Id]);
		// Otra lectura no lo vuelve a crear.
		MovimientosFlotillaController.getDatos(pol.Id);
		System.assertEquals(1, [SELECT COUNT() FROM Inciso_Flotilla__c WHERE Poliza__c = :pol.Id]);
		List<Object> vs = (List<Object>) d.get('vehiculos');
		System.assertEquals(1, vs.size());
		Map<String, Object> v = (Map<String, Object>) vs[0];
		System.assertEquals('KIA SPORTAGE SXL AWD L4 IMP AUT', v.get('descripcion'));
		System.assertEquals(254900, (Decimal) v.get('valor'));
		System.assertEquals(2019, v.get('modelo'));
		System.assertEquals(true, v.get('activo'));
		System.assertEquals(false, MovimientosFlotillaController.getDatos(poliza().Id).get('soloLectura'), 'La flotilla con incisos se edita');
	}

	/**
	 * @creation date: 26/11/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Póliza individual de autos (de una oportunidad Individual): el vehículo del bien solo se consulta y no
	 *               se vuelve inciso.
	 * @return void
	 */
	@isTest
	static void testFlotillaIndividual() {
		Account acc = [SELECT Id FROM Account WHERE Name = 'Empresa Flotilla Test' LIMIT 1];
		Opportunity opp = [SELECT Id FROM Opportunity WHERE Name = 'Opp Renovacion Flotilla' LIMIT 1];
		opp.Tipo_Contratacion__c = 'Individual';
		update opp;
		Datetime inicio = Datetime.now();
		InsurancePolicy ind = new InsurancePolicy(Moneda__c = 'MXN', Name = 'POL-AUTO-IND-2', NameInsuredId = acc.Id, Status = 'Inicial', PremiumAmount = 1000,
			PaymentDueDate = Date.today().addDays(30), EffectiveDate = inicio, ExpirationDate = inicio.addDays(365), SourceOpportunityId = opp.Id);
		ind.put('Ramo__c', 'Automoviles');
		for (Schema.PicklistEntry pe : InsurancePolicy.PremiumFrequency.getDescribe().getPicklistValues()) {
			if (pe.isActive()) { ind.PremiumFrequency = pe.getValue(); break; }
		}
		insert ind;
		CustomerProperty cp = new CustomerProperty(PrimaryOwnerId = acc.Id, Make = 'KIA', MakeYear = 2019, Description = 'RIO');
		insert cp;
		insert new InsurancePolicyAsset(InsurancePolicyId = ind.Id, AssetName = 'RIO', CustomerPropertyId = cp.Id, IsActive = true,
			StandardPremiumAmount = 1000, EffectiveFromDate = Date.today());
		Test.startTest();
		Map<String, Object> d = MovimientosFlotillaController.getDatos(ind.Id);
		Test.stopTest();
		System.assertEquals(true, d.get('soloLectura'), 'Individual: solo consulta');
		System.assertEquals(0, [SELECT COUNT() FROM Inciso_Flotilla__c WHERE Poliza__c = :ind.Id], 'La individual no crea incisos');
	}

	/**
	 * @creation date: 26/11/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Flotilla en Salesforce sin el trámite de GMM: el movimiento no lleva solicitud y queda cerrado.
	 * @return void
	 */
	@isTest
	static void testFlotillaSinTramite() {
		InsurancePolicy pol = poliza();
		Id inc2 = inciso(pol.Id, SERIE_2);
		Test.startTest();
		Map<String, Object> r = MovimientosFlotillaController.aplicar(pol.Id, JSON.serialize(new List<Object>{
			mov('cambio', inc2, new Map<String, Object>{ 'prima' => 12500 }, Date.today())
		}));
		Test.stopTest();
		System.assertEquals(null, r.get('solicitud'), 'Sin solicitud');
		System.assertEquals('Aprobado', [SELECT Status FROM InsurancePolicyTransaction WHERE TransactionNumber = 'END-V1' AND InsurancePolicyId = :pol.Id LIMIT 1].Status,
			'Con sus movimientos cerrados el endoso nace Aprobado');
		Movimiento_Poliza__c m = [SELECT Solicitud__c, Fecha_Cierre__c FROM Movimiento_Poliza__c WHERE Inciso__c = :inc2 ORDER BY CreatedDate DESC LIMIT 1];
		System.assertEquals(null, m.Solicitud__c);
		System.assertNotEquals(null, m.Fecha_Cierre__c, 'Queda cerrado');
	}

	/**
	 * @creation date: 24/11/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Corregir un registro no crea otro movimiento: queda en el detalle del que sigue abierto.
	 * @return void
	 */
	@isTest
	static void testCorregirSinMovimiento() {
		InsurancePolicy pol = poliza();
		Id reg = inciso(pol.Id, SERIE_2);
		Movimiento_Poliza__c alta = new Movimiento_Poliza__c(Poliza__c = pol.Id, Inciso__c = reg, Tipo__c = 'Alta', Fecha_Movimiento__c = Date.today(),
			Solicitud__c = 'SOL-0001', Contexto__c = 'Endoso');
		insert alta;
		Test.startTest();
		Map<String, Object> r = MovimientosFlotillaController.aplicar(pol.Id, JSON.serialize(new Map<String, Object>{
			'movimientos' => new List<Object>{ new Map<String, Object>{ 'tipo' => 'cambio', 'id' => reg, 'fecha' => String.valueOf(Date.today()),
				'datos' => new Map<String, Object>{ 'placas' => 'NVA123' }, 'sinMovimiento' => true, 'movimientoId' => alta.Id } } }));
		Test.stopTest();
		System.assertEquals(1, r.get('cambios'));
		List<Movimiento_Poliza__c> movs = [SELECT Tipo__c, Detalle__c FROM Movimiento_Poliza__c WHERE Poliza__c = :pol.Id];
		System.assertEquals(1, movs.size(), 'No se crea otro movimiento');
		System.assert(String.isNotBlank(movs[0].Detalle__c), 'La corrección queda en el alta');
	}
}
