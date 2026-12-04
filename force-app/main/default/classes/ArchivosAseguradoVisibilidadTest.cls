/**
 * @creation date: 02/12/2026
 * @author: Sergio Uribe Toledo - Volestra
 * @description: Pruebas de ArchivosAseguradoVisibilidad (por el trigger de ContentDocumentLink).
 */
@isTest
private class ArchivosAseguradoVisibilidadTest {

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

	static Id documento(String titulo) {
		ContentVersion v = new ContentVersion(Title = titulo, PathOnClient = titulo + '.pdf', VersionData = Blob.valueOf('pdf'));
		insert v;
		return [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :v.Id].ContentDocumentId;
	}

	/**
	 * @description: El archivo ligado al contacto o al registro de un asegurado de una póliza de empresa queda visible
	 * en el sitio; el de un contacto que no es asegurado no cambia.
	 */
	@isTest
	static void testPublicaArchivosDeAsegurados() {
		Account empresa = new Account(Name = 'Empresa Archivos');
		insert empresa;
		Contact asegurado = new Contact(LastName = 'Asegurado', AccountId = empresa.Id);
		Contact otro = new Contact(LastName = 'Otro', AccountId = empresa.Id);
		insert new List<Contact>{ asegurado, otro };
		InsurancePolicy p = poliza(empresa.Id, 'ARCH-001');
		insert p;
		InsurancePolicyParticipant pp = new InsurancePolicyParticipant(InsurancePolicyId = p.Id,
			PrimaryParticipantContactId = asegurado.Id, IsActiveParticipant = true,
			Role = InsurancePolicyParticipant.Role.getDescribe().getPicklistValues()[0].getValue());
		insert pp;

		Id cert = documento('CERT');
		Id tarj = documento('TARJ');
		Id ajeno = documento('AJENO');
		Test.startTest();
		insert new List<ContentDocumentLink>{
			new ContentDocumentLink(ContentDocumentId = cert, LinkedEntityId = asegurado.Id, ShareType = 'V', Visibility = 'InternalUsers'),
			new ContentDocumentLink(ContentDocumentId = tarj, LinkedEntityId = pp.Id, ShareType = 'V', Visibility = 'InternalUsers'),
			new ContentDocumentLink(ContentDocumentId = ajeno, LinkedEntityId = otro.Id, ShareType = 'V', Visibility = 'InternalUsers')
		};
		Test.stopTest();

		Map<Id, String> vis = new Map<Id, String>();
		Set<Id> entidades = new Set<Id>{ asegurado.Id, otro.Id, pp.Id };
		for (ContentDocumentLink l : [SELECT ContentDocumentId, Visibility FROM ContentDocumentLink
				WHERE LinkedEntityId IN :entidades]) {
			vis.put(l.ContentDocumentId, l.Visibility);
		}
		System.assertEquals('AllUsers', vis.get(cert), 'Archivo en el contacto del asegurado');
		System.assertEquals('AllUsers', vis.get(tarj), 'Archivo en el registro del asegurado');
		System.assertEquals('InternalUsers', vis.get(ajeno), 'Un contacto que no es asegurado no cambia');
	}
}
