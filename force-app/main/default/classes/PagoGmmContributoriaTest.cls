/**
 *   @name: PagoGmmContributoriaTest
 *   @version: 1.0
 *   @creation date: 09/12/2026
 *   @author: Sergio Uribe Toledo - Volestra
 *   @description: Pruebas de PagoGmmContributoria: el correo con los datos de pago de cada certificado.
 */
@isTest
private class PagoGmmContributoriaTest {

	@testSetup
	static void datos() {
		Account a = new Account(Name = 'PCE Paragon Prueba', AnnualRevenue = 100);
		insert a;
		Contact victor = new Contact(AccountId = a.Id, FirstName = 'VICTOR HUGO', LastName = 'DE LEON PRUEBA', Email = 'familia@ejemplo.test');
		Contact sara = new Contact(AccountId = a.Id, FirstName = 'SARA', LastName = 'DE LEON', Email = 'familia@ejemplo.test');
		Contact ana = new Contact(AccountId = a.Id, FirstName = 'ANA', LastName = 'SIN CORREO');
		insert new List<Contact>{ victor, sara, ana };
		InsurancePolicy pol = new InsurancePolicy(Name = System.Label.Polizas_Pago_Directo_GMM.split(',')[0].trim(), NameInsuredId = a.Id,
			Status = 'Inicial', PremiumAmount = 1000, PaymentDueDate = Date.today().addDays(30), Categoria__c = '00 HIJOS MAYORES',
			EffectiveDate = Datetime.newInstance(2026, 12, 1, 12, 0, 0), ExpirationDate = Datetime.newInstance(2027, 12, 1, 12, 0, 0));
		pol.put('Ramo__c', 'GMM');
		List<Schema.PicklistEntry> monedas = InsurancePolicy.Moneda__c.getDescribe().getPicklistValues();
		pol.put('Moneda__c', monedas.isEmpty() ? 'MXN' : monedas[0].getValue());
		for (Schema.PicklistEntry pe : InsurancePolicy.PremiumFrequency.getDescribe().getPicklistValues()) {
			if (pe.isActive()) { pol.PremiumFrequency = pe.getValue(); break; }
		}
		insert pol;
		Schema.DescribeFieldResult rol = InsurancePolicyParticipant.Role.getDescribe();
		String asegurado = CensoColectivoController.valorPicklist(rol, new List<String>{ 'Asegurado', 'Insured' });
		InsurancePolicyParticipant t = new InsurancePolicyParticipant(InsurancePolicyId = pol.Id, Role = asegurado, PrimaryParticipantContactId = victor.Id,
			ParticipantName = 'VICTOR HUGO DE LEON PRUEBA', ParticipantCode = '0000000001', IsActiveParticipant = true, TermPremiumAmount = 50000.40);
		insert new List<InsurancePolicyParticipant>{ t,
			new InsurancePolicyParticipant(InsurancePolicyId = pol.Id, Role = asegurado, PrimaryParticipantContactId = sara.Id,
				ParticipantName = 'SARA DE LEON', ParticipantCode = '0000000002', IsActiveParticipant = true, TermPremiumAmount = 12000),
			new InsurancePolicyParticipant(InsurancePolicyId = pol.Id, Role = asegurado, PrimaryParticipantContactId = ana.Id,
				ParticipantName = 'ANA SIN CORREO', ParticipantCode = '0000000003', IsActiveParticipant = true, TermPremiumAmount = 1000) };
		insert new InsurancePolicyParticipant(InsurancePolicyId = pol.Id, RelatedInsPolicyParticipantId = t.Id,
			Role = CensoColectivoController.valorPicklist(rol, new List<String>{ 'Miembro familiar', 'FamilyMember' }),
			ParticipantName = 'LUCIA PEREZ EJEMPLO', ParticipantCode = '0000000001', IsActiveParticipant = true, TermPremiumAmount = 66150.40);
		insert new Document(Name = 'Liga formato', DeveloperName = 'Correo_GMM_Liga_Formato_Facturacion', FolderId = UserInfo.getUserId(),
			IsPublic = true, Url = 'https://ejemplo.test/formato');
	}

	static InsurancePolicy poliza() {
		return PagoGmmContributoria.polizaDe([SELECT Id FROM InsurancePolicy LIMIT 1].Id);
	}

	static List<Id> participantes() {
		return new List<Id>(new Map<Id, InsurancePolicyParticipant>([SELECT Id FROM InsurancePolicyParticipant]).keySet());
	}

	static String errorAlEnviar(List<Id> ids, String fecha) {
		try {
			PagoGmmContributoria.enviar(poliza().Id, ids, fecha, null);
		} catch (AuraHandledException e) {
			return e.getMessage();
		}
		return null;
	}

	@isTest
	static void correoDeUnCertificado() {
		InsurancePolicy pol = poliza();
		RenovacionGmmContributoria.Familia f;
		for (RenovacionGmmContributoria.Familia x : RenovacionGmmContributoria.familias(pol.Id)) {
			if (x.titular.ParticipantCode == '0000000001') { f = x; }
		}
		// La plantilla real: prueba que todos sus marcadores se llenan.
		Messaging.SingleEmailMessage m = PagoGmmContributoria.armar(f, pol, Date.newInstance(2026, 12, 20), PagoGmmContributoria.plantilla());
		Assert.areEqual('Víctor Hugo, realiza el pago de tu póliza de Gastos Médicos Mayores antes del 20/12/2026', m.getSubject());
		String html = m.getHtmlBody();
		String compacta = pol.Name.replace('-', '');
		for (String t : new List<String>{ 'Hola, Víctor Hugo:', '>Hijos mayores<', '01/12/2026 al 01/12/2027', System.Label.CLABE_Pago_Directo_GMM, '>' + compacta + ' CERT 1 DE LEON<',
			'</strong> 1<br>', '>1</td>',
			'>$116,150.80<', '>$50,000.40<', '>$66,150.40<', 'Lucía Pérez Ejemplo', '>Titular<', '>Dependiente<', 'https://ejemplo.test/formato',
			'Certificado%201%20-%20V%C3%ADctor%20Hugo%20de%20Le%C3%B3n%20Prueba', 'Monto%20pagado%3A%20%24116%2C150.80' }) {
			Assert.isTrue(html.contains(t), 'Falta en el correo: ' + t);
		}
		Assert.isFalse(html.contains('{{') || html.contains('{!') || html.contains('<!-- '), 'Quedó un marcador sin llenar');
	}

	@isTest
	static void unCorreoPorCertificadoSinMarcarEnviado() {
		Test.startTest();
		Map<String, Object> r;
		try {
			r = PagoGmmContributoria.enviar(poliza().Id, participantes(), String.valueOf(Date.today().addDays(5)), 'copia@ejemplo.test');
		} catch (AuraHandledException e) {
			// Org sin entrega de correo habilitada.
			return;
		}
		Test.stopTest();
		// Los dos titulares comparten dirección y cada uno recibe el suyo; el dependiente no recibe uno propio.
		Assert.areEqual(2, r.get('enviados'));
		Assert.areEqual(1, ((List<String>) r.get('errores')).size(), 'Solo falta quien no tiene correo');
		Assert.areEqual(0, [SELECT COUNT() FROM InsurancePolicyParticipant WHERE Correo_Enviado__c = true]);
		Task t = [SELECT Subject, Description FROM Task WHERE Subject LIKE 'Datos de pago%' LIMIT 1];
		Assert.isTrue(t.Description.contains('$116,150.80') && t.Description.contains(' CERT 2 DE LEON'), t.Description);
	}

	@isTest
	static void noEnviaSinDatosCompletos() {
		List<Id> ids = participantes();
		String manana = String.valueOf(Date.today().addDays(1));
		Assert.isNotNull(errorAlEnviar(new List<Id>(), manana));
		Assert.isNotNull(errorAlEnviar(ids, null));
		Assert.isNotNull(errorAlEnviar(ids, String.valueOf(Date.today().addDays(-1))));
		InsurancePolicy pol = poliza();
		Assert.isNull(PagoGmmContributoria.faltaEnPoliza(pol));
		pol.Categoria__c = null;
		Assert.isTrue(PagoGmmContributoria.faltaEnPoliza(pol).contains('categoría'));
		pol.Name = 'GMG-OTRA';
		Assert.isTrue(PagoGmmContributoria.faltaEnPoliza(pol).contains('solo aplica'));
	}

	@isTest
	static void conceptoYClabe() {
		Map<String, String> casos = new Map<String, String>{ 'PÉREZ EJEMPLO' => 'PEREZ', 'DEL VALLE EJEMPLO' => 'DEL VALLE', 'DE LA CRUZ EJEMPLO' => 'DE LA CRUZ',
			'Núñez' => 'NUNEZ' };
		for (String apellidos : casos.keySet()) {
			InsurancePolicyParticipant p = new InsurancePolicyParticipant(ParticipantCode = '0000000999',
				PrimaryParticipantContact = new Contact(LastName = apellidos));
			Assert.areEqual('GMG27888 CERT 999 ' + casos.get(apellidos), PagoGmmContributoria.concepto('GMG-27888', p));
		}
		Assert.areEqual('', PagoGmmContributoria.apellidoPaterno(new InsurancePolicyParticipant()));
		Assert.areEqual('Jubilados', PagoGmmContributoria.grupo('00 JUBILADOS'));
		Assert.isTrue(PagoGmmContributoria.clabeValida(System.Label.CLABE_Pago_Directo_GMM));
		Assert.isTrue(PagoGmmContributoria.clabeValida('646000000000000008'));
		Assert.isFalse(PagoGmmContributoria.clabeValida('646000000000000007'));
		// Válida, pero de otro banco.
		Assert.isFalse(PagoGmmContributoria.clabeValida('032180000118359719'));
		Assert.isFalse(PagoGmmContributoria.clabeValida('64600000'));
	}
}
