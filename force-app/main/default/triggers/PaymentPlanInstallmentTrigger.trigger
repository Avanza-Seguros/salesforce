/**
 *   @name: PaymentPlanInstallmentTrigger
 *   @version: 1.0
 *   @creation date: 11/06/2026
 *   @author: Javier Torres - Volestra
 *   @description: Recalcula el estado del PaymentPlan__c padre cuando sus cuotas
 *                 cambian de estado (insert/update). Delega en
 *                 PaymentPlanInstallmentTriggerHandler.
 */
trigger PaymentPlanInstallmentTrigger on PaymentPlanInstallment__c(
	before insert,
	before update,
	after insert,
	after update
) {
	if (Trigger.isBefore) {
		// La cuota que se cancela o se condona fija el tipo de cambio de ese día; si se reabre, lo pierde.
		CollectionExchangeRateService.stampClosedInstallments(
			Trigger.new,
			Trigger.oldMap
		);
	}
	if (Trigger.isAfter) {
		PaymentPlanInstallmentTriggerHandler.handleAfterTrigger(
			Trigger.new,
			Trigger.isInsert ? null : Trigger.oldMap
		);
	}
}
