/**
 * @creation date: 02/12/2026
 * @author: Sergio Uribe Toledo - Volestra
 * @description: Archivos de cada asegurado (certificado, tarjeta, carta de antigüedad...) visibles en el sitio de
 *   empresas. Un archivo que se liga desde Salesforce queda por omisión solo para usuarios internos (Visibility
 *   InternalUsers) y el usuario del sitio no lo ve aunque la póliza sea suya. Al ligarlo al contacto o al registro de un
 *   asegurado de una póliza de empresa (contratante que no es persona física), se publica para el sitio (AllUsers).
 *   El sitio sigue mostrando los archivos solo al contratante (PortalPolizasMovimientos / PortalPolizasPestanas).
 */
public without sharing class ArchivosAseguradoVisibilidad {

	/**
	 * @creation date: 02/12/2026
	 * @author: Sergio Uribe Toledo - Volestra
	 * @description: Antes de insertar los enlaces: los que van a un asegurado de póliza de empresa quedan visibles para
	 * el sitio.
	 * @param enlaces: Trigger.new de ContentDocumentLink (before insert)
	 * @return void
	 */
	public static void publicar(List<ContentDocumentLink> enlaces) {
		Set<Id> contactos = new Set<Id>();
		Set<Id> participantes = new Set<Id>();
		for (ContentDocumentLink l : enlaces) {
			if (l.LinkedEntityId == null || l.Visibility == 'AllUsers') { continue; }
			Schema.SObjectType t = l.LinkedEntityId.getSObjectType();
			if (t == Contact.SObjectType) { contactos.add(l.LinkedEntityId); }
			else if (t == InsurancePolicyParticipant.SObjectType) { participantes.add(l.LinkedEntityId); }
		}
		if (contactos.isEmpty() && participantes.isEmpty()) { return; }
		Set<Id> deEmpresa = new Set<Id>();
		for (InsurancePolicyParticipant p : [
			SELECT Id, PrimaryParticipantContactId FROM InsurancePolicyParticipant
			WHERE (PrimaryParticipantContactId IN :contactos OR Id IN :participantes)
				AND InsurancePolicy.NameInsuredId != null AND InsurancePolicy.NameInsured.IsPersonAccount = false
			LIMIT 5000
		]) {
			deEmpresa.add(p.Id);
			if (p.PrimaryParticipantContactId != null) { deEmpresa.add(p.PrimaryParticipantContactId); }
		}
		for (ContentDocumentLink l : enlaces) {
			if (l.LinkedEntityId != null && deEmpresa.contains(l.LinkedEntityId)) { l.Visibility = 'AllUsers'; }
		}
	}
}
