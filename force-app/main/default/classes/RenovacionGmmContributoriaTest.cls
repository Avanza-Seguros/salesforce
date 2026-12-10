/**
 *   @name: RenovacionGmmContributoriaTest
 *   @version: 1.0
 *   @creation date: 26/11/2026
 *   @author: Sergio Uribe Toledo - Volestra
 *   @description: Pruebas de RenovacionGmmContributoria: el correo de renovación de GMM contributorio por titular, desde los
 *                 asegurados de la póliza.
 */
@isTest
private class RenovacionGmmContributoriaTest {

	@testSetup
	static void datos() {
		Account a = new Account(Name = 'PCE Paragon Prueba', AnnualRevenue = 100);
		insert a;
		Contact victor = new Contact(AccountId = a.Id, LastName = 'DE LEON PRUEBA VICTOR HUGO', Email = 'victor@ejemplo.test');
		Contact lucia = new Contact(AccountId = a.Id, LastName = 'PEREZ EJEMPLO LUCIA');
		Contact ana = new Contact(AccountId = a.Id, LastName = 'SIN CORREO ANA');
		insert new List<Contact>{ victor, lucia, ana };
		InsurancePolicy pol = new InsurancePolicy(Moneda__c = 'MXN', Name = 'GMG-PRUEBA-REN', NameInsuredId = a.Id, Status = 'Inicial', PremiumAmount = 1000, PaymentDueDate = Date.today().addDays(30),
			EffectiveDate = Datetime.newInstance(2026, 12, 1, 12, 0, 0), ExpirationDate = Datetime.newInstance(2027, 12, 1, 12, 0, 0));
		pol.put('Ramo__c', 'GMM');
		for (Schema.PicklistEntry pe : InsurancePolicy.PremiumFrequency.getDescribe().getPicklistValues()) {
			if (pe.isActive()) { pol.PremiumFrequency = pe.getValue(); break; }
		}
		insert pol;
		Schema.DescribeFieldResult rol = InsurancePolicyParticipant.Role.getDescribe();
		String rolAsegurado = CensoColectivoController.valorPicklist(rol, new List<String>{ 'Asegurado', 'Insured' });
		InsurancePolicyParticipant t = new InsurancePolicyParticipant(InsurancePolicyId = pol.Id, Role = rolAsegurado,
			PrimaryParticipantContactId = victor.Id, ParticipantName = 'DE LEON PRUEBA VICTOR HUGO', ParticipantCode = 'JUB-001', IsActiveParticipant = true,
			TermPremiumAmount = 50000.40, FechaNacimiento__c = Date.today().addYears(-60).addDays(-10));
		t.put('Categoria__c', 'JUBILADOS');
		InsurancePolicyParticipant sin = new InsurancePolicyParticipant(InsurancePolicyId = pol.Id, Role = rolAsegurado,
			PrimaryParticipantContactId = ana.Id, ParticipantName = 'SIN CORREO ANA', ParticipantCode = 'JUB-002', IsActiveParticipant = true, TermPremiumAmount = 1000);
		sin.put('Categoria__c', 'JUBILADOS');
		insert new List<InsurancePolicyParticipant>{ t, sin };
		InsurancePolicyParticipant dep = new InsurancePolicyParticipant(InsurancePolicyId = pol.Id,
			Role = CensoColectivoController.valorPicklist(rol, new List<String>{ 'Miembro familiar', 'FamilyMember' }),
			PrimaryParticipantContactId = lucia.Id, ParticipantName = 'PEREZ EJEMPLO LUCIA', RelatedInsPolicyParticipantId = t.Id,
			ParticipantCode = 'JUB-001', IsActiveParticipant = true, TermPremiumAmount = 66150.40, FechaNacimiento__c = Date.today().addYears(-65).addDays(-10));
		dep.put('Categoria__c', 'JUBILADOS');
		insert dep;
	}

	static Id poliza() { return [SELECT Id FROM InsurancePolicy WHERE Name = 'GMG-PRUEBA-REN' LIMIT 1].Id; }

	@isTest
	static void correoDeUnaFamilia() {
		Id polId = poliza();
		RenovacionGmmContributoria.Familia f;
		for (RenovacionGmmContributoria.Familia x : RenovacionGmmContributoria.familias(polId)) {
			if (x.titular.ParticipantCode == 'JUB-001') { f = x; }
		}
		Assert.areEqual(2, f.miembros.size());
		Assert.areEqual('victor@ejemplo.test', f.correo);
		Assert.areEqual('Víctor Hugo', f.nombrePila);
		RenovacionGmmContributoria.Envio e = new RenovacionGmmContributoria.Envio();
		e.empresa = 'PCE Paragon';
		e.aseguradora = 'Seguros Monterrey';
		e.inicio = Date.newInstance(2026, 12, 1);
		e.fin = Date.newInstance(2027, 12, 1);
		e.fechaLimite = Date.newInstance(2026, 12, 10);
		e.derecho = 130;
		EmailTemplate tpl = new EmailTemplate(Subject = '{{NOMBRE}}, confirma la renovación de tu póliza de Gastos Médicos Mayores {{PERIODO}}',
			HtmlValue = '{{AVISO_PRUEBA}}<p>{{NOMBRE_COMPLETO}} {{CATEGORIA}} {{EMPRESA}} {{INICIO}} al {{FIN}} {{FECHA_LIMITE}} {{NUM_ASEGURADOS}}</p>'
				+ '<table>{{FILAS}}</table><p>{{PRIMA_NETA}}|{{DERECHO}}|{{IVA}}|{{TOTAL}}|{{PRIMA_DIARIA}}</p>'
				+ '<a href="mailto:x@y.z?subject={{PERIODO}}%20-%20{{NOMBRE_COMPLETO}}&body={{LISTA_ASEGURADOS}}">Sí</a>');
		Map<String, String> c = RenovacionGmmContributoria.armar(f, e, tpl, new Map<String, String>());
		Assert.areEqual(null, RenovacionGmmContributoria.vistaPrevia(polId, polId, '2026-12-10', 130));
		Assert.areEqual('Víctor Hugo, confirma la renovación de tu póliza de Gastos Médicos Mayores 2026-2027', c.get('asunto'));
		for (String t : new List<String>{ 'De León Prueba Víctor Hugo JUBILADOS PCE Paragon 01/12/2026 al 01/12/2027 10/12/2026 2',
			'$100,000.00|$130.00|$16,020.80|$116,150.80|$318.22', '$66,150.40', '>65<', '>60<', 'Pérez Ejemplo Lucía',
			'subject=2026-2027%20-%20De%20Le%C3%B3n%20Prueba%20V%C3%ADctor%20Hugo', '%0A-%20P%C3%A9rez%20Ejemplo%20Luc%C3%ADa' }) {
			Assert.isTrue(c.get('html').contains(t), t + ' en ' + c.get('html'));
		}
	}

	@isTest
	static void enviaYMarcaLaFamilia() {
		Id polId = poliza();
		List<Id> ids = new List<Id>();
		for (InsurancePolicyParticipant p : [SELECT Id FROM InsurancePolicyParticipant WHERE InsurancePolicyId = :polId AND RelatedInsPolicyParticipantId = null]) {
			ids.add(p.Id);
		}
		Map<String, Object> r;
		Test.startTest();
		try {
			r = RenovacionGmmContributoria.enviar(polId, ids, '2026-12-10', 130, 'Copia@Ejemplo.test; copia@ejemplo.test');
		} catch (AuraHandledException e) {
			// Org sin entrega de correo habilitada.
			Assert.isTrue(e.getMessage().contains('correo'), e.getMessage());
		}
		Test.stopTest();
		if (r == null) { return; }
		Assert.areEqual(1, r.get('enviados'), String.valueOf(r));
		Assert.isTrue(String.valueOf(r.get('errores')).contains('SIN CORREO ANA'), String.valueOf(r));
		Assert.areEqual(2, [SELECT COUNT() FROM InsurancePolicyParticipant WHERE InsurancePolicyId = :polId AND Correo_Enviado__c = true]);
	}

	@isTest
	static void validacionesYNombres() {
		Id polId = poliza();
		Id uno = [SELECT Id FROM InsurancePolicyParticipant WHERE InsurancePolicyId = :polId LIMIT 1].Id;
		for (List<Object> caso : new List<List<Object>>{
			new List<Object>{ new List<Id>(), '2026-12-10', 130, 'al menos', null },
			new List<Object>{ new List<Id>{ uno }, null, 130, 'fecha límite', null },
			new List<Object>{ new List<Id>{ uno }, '2026-12-10', -1, 'negativo', null },
			new List<Object>{ new List<Id>{ uno }, '2026-12-10', 130, 'no es válido', 'a@b.com, malo' } }) {
			try {
				RenovacionGmmContributoria.enviar(polId, (List<Id>) caso[0], (String) caso[1], (Decimal) caso[2], (String) caso[4]);
				Assert.fail('Debió fallar: ' + caso);
			} catch (AuraHandledException e) {
				Assert.isTrue(e.getMessage().contains((String) caso[3]), e.getMessage());
			}
		}
		Map<String, String> casos = new Map<String, String>{
			'PRUEBA EJEMPLO JOSE RAMON' => 'José Ramón', 'RAMIREZ EJEMPLO JOSE DE JESUS' => 'José de Jesús',
			'PRUEBA EJEMPLO MARIA DEL CARMEN' => 'María del Carmen', 'JUAN CARLOS PRUEBA EJEMPLO' => 'Juan Carlos',
			'PRUEBA GIL EJEMPLO ANA LUISA' => 'Ana Luisa', 'XYZ QWERTY' => 'Xyz Qwerty',
			'PRUEBA EJEMPLO LUZ MARIA DE LOS DOLORES' => 'Luz María de los Dolores', 'PRUEBA EJEMPLO FELIPE DE JESUS' => 'Felipe de Jesús',
			'PRUEBA MARTIN SAMANTHA' => 'Samantha', 'PEREZ LOPEZ XOCHIQUETZAL' => 'Xochiquetzal', 'ABC DEF GHI JKL' => 'Ghi Jkl', 'DE LEON PRUEBA VICTOR HUGO' => 'Víctor Hugo' };
		for (String n : casos.keySet()) { Assert.areEqual(casos.get(n), RenovacionGmmContributoria.primerNombre(n), n); }
		Assert.areEqual('Ana de la Torre y López', RenovacionGmmContributoria.nombreVisible('ANA DE LA TORRE Y LOPEZ'));
		Assert.areEqual(null, RenovacionGmmContributoria.edadDe(new InsurancePolicyParticipant()));
		// Celda con varios correos: el primero válido.
		Assert.areEqual('uno@ejemplo.test', CensoColectivoController.primerCorreo(' uno@ejemplo.test / Dos@ejemplo.test'));
		Assert.areEqual('b@y.com', CensoColectivoController.primerCorreo('sin correo; b@y.com, c@z.com'));
		Assert.areEqual(null, CensoColectivoController.primerCorreo('N/A'));
		// Solo con la edad del listado (sin fecha de nacimiento).
		Assert.areEqual(40, RenovacionGmmContributoria.edadDe(new InsurancePolicyParticipant(Edad__c = 40)));
		Assert.areEqual(33, CensoColectivoController.participante(new GroupCensusMember(Name = 'X', LastName = 'X', Edad__c = 33), null, null, null).Edad__c);
		Assert.areEqual(new List<String>{ 'mariana@x.com', 'marco@x.com' }, RenovacionGmmContributoria.correos(' Mariana@x.com,marco@x.com ; mariana@x.com'));
	}
}
