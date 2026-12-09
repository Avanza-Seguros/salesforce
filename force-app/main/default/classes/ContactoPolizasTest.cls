/**
 * @creation date: 09/12/2026
 * @author: Sergio Uribe Toledo - Volestra
 * @description: Pruebas unitarias de ContactoPolizas y de sus triggers (pólizas de seguro del contacto).
 */
@isTest
private class ContactoPolizasTest {

	/**
	 * @creation date: 09/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Una cuenta con dos pólizas (CP-A, la más antigua, y CP-B) y tres contactos sin póliza.
	 * @return void
	 */
	@testSetup
	static void setup() {
		Account acc = DatosPruebaPolizas.createInsuredAccount();
		InsurancePolicy a = DatosPruebaPolizas.buildCompletePolicy(acc.Id, 'Inicial', frecuencia(), 1000, Date.today().addDays(30));
		a.Name = 'CP-A';
		a.Moneda__c = 'MXN';
		a.EffectiveDate = Datetime.now().addDays(-100);
		a.ExpirationDate = Datetime.now().addDays(265);
		InsurancePolicy b = a.clone(false, true);
		b.Name = 'CP-B';
		b.EffectiveDate = Datetime.now().addDays(-10);
		b.ExpirationDate = Datetime.now().addDays(355);
		insert new List<InsurancePolicy>{ a, b };
		List<Contact> contactos = new List<Contact>();
		for (Integer i = 1; i <= 3; i++) {
			contactos.add(new Contact(FirstName = 'Titular', LastName = 'Prueba Polizas ' + i, AccountId = acc.Id));
		}
		insert contactos;
	}

	/** Primera frecuencia de pago activa del org. */
	static String frecuencia() {
		for (Schema.PicklistEntry pe : InsurancePolicy.PremiumFrequency.getDescribe().getPicklistValues()) {
			if (pe.isActive()) { return pe.getValue(); }
		}
		return null;
	}

	static InsurancePolicy poliza(String numero) {
		return [SELECT Id, Name, NameInsuredId, Status FROM InsurancePolicy WHERE Name = :numero];
	}

	static Contact contacto(Integer i) {
		String apellido = 'Prueba Polizas ' + i;
		return [SELECT Id, Polizas_de_Seguro__c FROM Contact WHERE LastName = :apellido];
	}

	static InsurancePolicyParticipant asegurado(String numero, Integer i) {
		InsurancePolicy p = poliza(numero);
		return new InsurancePolicyParticipant(InsurancePolicyId = p.Id, PrimaryParticipantAccountId = p.NameInsuredId,
			PrimaryParticipantContactId = contacto(i).Id, IsActiveParticipant = true,
			Role = InsurancePolicyParticipant.Role.getDescribe().getPicklistValues()[0].getValue());
	}

	/** Alta, segunda póliza, baja, cambio de contacto, borrado y restauración del asegurado. */
	@isTest
	static void testMovimientosDelAsegurado() {
		InsurancePolicyParticipant enA = asegurado('CP-A', 1);
		insert enA;
		System.assertEquals('CP-A', contacto(1).Polizas_de_Seguro__c, 'Alta');
		InsurancePolicyParticipant enB = asegurado('CP-B', 1);
		insert enB;
		System.assertEquals('CP-B, CP-A', contacto(1).Polizas_de_Seguro__c, 'Dos pólizas, primero la más reciente');

		enA.IsActiveParticipant = false;
		update enA;
		System.assertEquals('CP-B', contacto(1).Polizas_de_Seguro__c, 'Baja');

		enB.PrimaryParticipantContactId = contacto(2).Id;
		update enB;
		System.assertEquals(null, contacto(1).Polizas_de_Seguro__c, 'El contacto anterior ya no la tiene');
		System.assertEquals('CP-B', contacto(2).Polizas_de_Seguro__c, 'El contacto nuevo sí');

		// Límites nuevos: las automatizaciones del org ya gastaron más de la mitad y pasaría a segundo plano.
		Test.startTest();
		delete enB;
		System.assertEquals(null, contacto(2).Polizas_de_Seguro__c, 'Asegurado borrado, consultas: ' + Limits.getQueries()
			+ ', en segundo plano: ' + Limits.getQueueableJobs());
		undelete enB;
		System.assertEquals('CP-B', contacto(2).Polizas_de_Seguro__c, 'Asegurado restaurado');
		Test.stopTest();
	}

	/** Donde hay Cobranza, una póliza con plan de pagos no se puede borrar: se quita antes (en PROD no existe el objeto). */
	static void quitarPlanes(Id polizaId) {
		if (!Schema.getGlobalDescribe().containsKey('PaymentPlan__c')) { return; }
		delete Database.query('SELECT Id FROM PaymentPlan__c WHERE InsurancePolicy__c = :polizaId');
	}

	/** Cambio de número, cancelación, reactivación, borrado y restauración de la póliza. */
	@isTest
	static void testMovimientosDeLaPoliza() {
		insert new List<InsurancePolicyParticipant>{ asegurado('CP-A', 1), asegurado('CP-B', 1), asegurado('CP-B', 2) };
		InsurancePolicy b = poliza('CP-B');
		Test.startTest();
		b.Name = 'CP-B2';
		update b;
		System.assertEquals('CP-B2, CP-A', contacto(1).Polizas_de_Seguro__c, 'Cambio de número');

		b.Status = 'Cancelado';
		update b;
		System.assertEquals('CP-A', contacto(1).Polizas_de_Seguro__c, 'Una póliza cancelada no cuenta');
		System.assertEquals(null, contacto(2).Polizas_de_Seguro__c);

		InsurancePolicy a = poliza('CP-A');
		quitarPlanes(a.Id);
		delete a;
		System.assertEquals(null, contacto(1).Polizas_de_Seguro__c, 'Póliza borrada');
		undelete a;
		System.assertEquals('CP-A', contacto(1).Polizas_de_Seguro__c, 'Póliza restaurada');
		Test.stopTest();
	}

	/** Con más contactos que los de una parte, se guardan en segundo plano. */
	@isTest
	static void testSegundoPlano() {
		insert new List<InsurancePolicyParticipant>{ asegurado('CP-A', 1), asegurado('CP-A', 2) };
		ContactoPolizas.POR_PARTE = 1;
		InsurancePolicy a = poliza('CP-A');
		a.Name = 'CP-A2';
		Test.startTest();
		update a;
		// Dentro del Queueable caben los dos: en pruebas no se prueba la cadena, solo el paso a segundo plano.
		ContactoPolizas.POR_PARTE = 200;
		System.assertEquals('CP-A', contacto(1).Polizas_de_Seguro__c, 'Todavía no se guarda');
		Test.stopTest();
		System.assertEquals('CP-A2', contacto(1).Polizas_de_Seguro__c);
		System.assertEquals('CP-A2', contacto(2).Polizas_de_Seguro__c);
	}

	/** La carga inicial llena los contactos vacíos y quita lo que no corresponde. */
	@isTest
	static void testLlenarTodos() {
		insert new List<InsurancePolicyParticipant>{ asegurado('CP-A', 1), asegurado('CP-B', 2) };
		update new List<Contact>{
			new Contact(Id = contacto(1).Id, Polizas_de_Seguro__c = null),
			new Contact(Id = contacto(2).Id, Polizas_de_Seguro__c = 'OTRA')
		};
		Test.startTest();
		System.assertNotEquals(null, ContactoPolizas.llenarTodos());
		Test.stopTest();
		System.assertEquals('CP-A', contacto(1).Polizas_de_Seguro__c);
		System.assertEquals('CP-B', contacto(2).Polizas_de_Seguro__c);
		System.assertEquals(null, contacto(3).Polizas_de_Seguro__c);
		System.assertEquals(0, ContactoPolizas.recalcular(new Set<Id>()), 'Sin contactos no hace nada');
	}
}
