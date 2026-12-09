/**
 * @creation date: 09/12/2026
 * @author: Sergio Uribe Toledo - Volestra
 * @description: Pólizas de seguro del contacto: al crear, cambiar o borrar un asegurado de póliza se recalcula el campo
 * «Pólizas de seguro» de su contacto. La lógica vive en ContactoPolizas.
 */
trigger ContactoPolizasTrigger on InsurancePolicyParticipant(after insert, after update, after delete, after undelete) {
	ContactoPolizas.alCambiarAsegurados(Trigger.new, Trigger.oldMap);
}
