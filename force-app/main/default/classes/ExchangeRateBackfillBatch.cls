/**
 *   @name: ExchangeRateBackfillBatch
 *   @version: 1.0
 *   @creation date: 03/12/2026
 *   @author: Javier Torres - Volestra
 *   @description: Completa los tipos de cambio que faltan en la cobranza: primero los cobros sin importe en
 *                 pesos (con el tipo de su fecha de pago) y después las cuotas canceladas o condonadas sin tipo
 *                 fijado (con el del día de su última modificación, que es cuando se cerraron). Sirve para el
 *                 relleno inicial de lo que ya existía y, cada día tras la carga de tipos de cambio, para lo que
 *                 se quedó sin tipo porque Banxico aún no lo había publicado. Lo que sigue sin tipo se queda
 *                 vacío y se reintenta al día siguiente.
 */
public with sharing class ExchangeRateBackfillBatch implements Database.Batchable<SObject> {
	public enum Stage {
		RECEIPTS,
		INSTALLMENTS
	}

	private static final Set<String> CLOSED_STATUSES = new Set<String>{
		'Cancelado',
		'Condonado'
	};

	// Apex no distingue mayúsculas: una variable «stage» taparía el tipo «Stage».
	private Stage currentStage;

	public ExchangeRateBackfillBatch() {
		this(Stage.RECEIPTS);
	}

	public ExchangeRateBackfillBatch(Stage firstStage) {
		this.currentStage = firstStage;
	}

	/**
	 * @description: Lanza el relleno solo si hay algo pendiente, para no ocupar un proceso cada día en vano.
	 * @return Id Trabajo lanzado, o null si no había nada que completar.
	 */
	public static Id runIfNeeded() {
		Boolean pendingReceipts =
			[
				SELECT COUNT()
				FROM PolicyPaymentReceipt__c
				WHERE
					amountMxn__c = NULL
					AND receiptAmount__c != NULL
					AND (receiptDate__c != NULL
					OR insurancePolicy__r.Moneda__c = 'MXN'
					OR insurancePolicy__r.Moneda__c = NULL)
				LIMIT 1
			] > 0;
		Boolean pendingInstallments =
			[
				SELECT COUNT()
				FROM PaymentPlanInstallment__c
				WHERE
					closedExchangeRate__c = NULL
					AND installmentStatus__c IN :CLOSED_STATUSES
				LIMIT 1
			] > 0;
		if (pendingReceipts) {
			return Database.executeBatch(
				new ExchangeRateBackfillBatch(Stage.RECEIPTS),
				200
			);
		}
		if (pendingInstallments) {
			return Database.executeBatch(
				new ExchangeRateBackfillBatch(Stage.INSTALLMENTS),
				200
			);
		}
		return null;
	}

	public Database.QueryLocator start(Database.BatchableContext context) {
		if (currentStage == Stage.RECEIPTS) {
			return Database.getQueryLocator(
				[
					SELECT Id, insurancePolicy__c, receiptDate__c, receiptAmount__c
					FROM PolicyPaymentReceipt__c
					WHERE
						amountMxn__c = NULL
						AND receiptAmount__c != NULL
						AND (receiptDate__c != NULL
						OR insurancePolicy__r.Moneda__c = 'MXN'
						OR insurancePolicy__r.Moneda__c = NULL)
				]
			);
		}
		return Database.getQueryLocator(
			[
				SELECT Id, paymentPlan__c, LastModifiedDate
				FROM PaymentPlanInstallment__c
				WHERE
					closedExchangeRate__c = NULL
					AND installmentStatus__c IN :CLOSED_STATUSES
			]
		);
	}

	public void execute(Database.BatchableContext context, List<SObject> scope) {
		if (currentStage == Stage.RECEIPTS) {
			List<PolicyPaymentReceipt__c> receipts = (List<PolicyPaymentReceipt__c>) scope;
			CollectionExchangeRateService.applyReceiptRates(receipts);
			List<PolicyPaymentReceipt__c> filled = new List<PolicyPaymentReceipt__c>();
			for (PolicyPaymentReceipt__c receipt : receipts) {
				if (receipt.amountMxn__c != null) {
					filled.add(
						new PolicyPaymentReceipt__c(
							Id = receipt.Id,
							exchangeRate__c = receipt.exchangeRate__c,
							exchangeRateDate__c = receipt.exchangeRateDate__c,
							amountMxn__c = receipt.amountMxn__c
						)
					);
				}
			}
			Database.update(filled, false);
			return;
		}
		List<PaymentPlanInstallment__c> installments = (List<PaymentPlanInstallment__c>) scope;
		List<Date> days = new List<Date>();
		for (PaymentPlanInstallment__c installment : installments) {
			days.add(installment.LastModifiedDate.date());
		}
		CollectionExchangeRateService.applyClosedRates(installments, days);
		List<PaymentPlanInstallment__c> filled = new List<PaymentPlanInstallment__c>();
		for (PaymentPlanInstallment__c installment : installments) {
			if (installment.closedExchangeRate__c != null) {
				filled.add(
					new PaymentPlanInstallment__c(
						Id = installment.Id,
						closedExchangeRate__c = installment.closedExchangeRate__c,
						closedExchangeRateDate__c = installment.closedExchangeRateDate__c
					)
				);
			}
		}
		Database.update(filled, false);
	}

	public void finish(Database.BatchableContext context) {
		if (currentStage == Stage.RECEIPTS && !Test.isRunningTest()) {
			Database.executeBatch(
				new ExchangeRateBackfillBatch(Stage.INSTALLMENTS),
				200
			);
		}
	}
}
