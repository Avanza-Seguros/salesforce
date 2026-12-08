/**
 *   @name: CollectionExchangeRateService
 *   @version: 1.0
 *   @creation date: 03/12/2026
 *   @author: Javier Torres - Volestra
 *   @description: Fija los tipos de cambio que no deben moverse en la cobranza. Un cobro guarda el tipo de su
 *                 fecha de pago y su importe en pesos; una cuota que se cancela o se condona guarda el tipo del
 *                 día en que se cerró (y lo pierde si se reabre). Lo que sigue abierto no se guarda: las fórmulas
 *                 lo pasan a pesos con el tipo de hoy. En pesos el tipo es 1. Sin tipo publicado para la fecha,
 *                 los campos quedan vacíos y el relleno diario los completa cuando el histórico ya la tiene.
 */
public with sharing class CollectionExchangeRateService {
	private static final Set<String> CLOSED_STATUSES = new Set<String>{
		'Cancelado',
		'Condonado'
	};

	/**
	 * @description: Antes de guardar cobros: calcula el tipo y el importe en pesos de los nuevos y de los que
	 *               cambian de fecha de pago, de importe o de póliza.
	 * @param receipts: Cobros del trigger.
	 * @param oldMap: Valores anteriores; null al crear.
	 */
	public static void stampReceipts(
		List<PolicyPaymentReceipt__c> receipts,
		Map<Id, PolicyPaymentReceipt__c> oldMap
	) {
		List<PolicyPaymentReceipt__c> toStamp = new List<PolicyPaymentReceipt__c>();
		for (PolicyPaymentReceipt__c receipt : receipts) {
			PolicyPaymentReceipt__c old = oldMap == null
				? null
				: oldMap.get(receipt.Id);
			if (
				old == null ||
				receipt.receiptDate__c != old.receiptDate__c ||
				receipt.receiptAmount__c != old.receiptAmount__c ||
				receipt.insurancePolicy__c != old.insurancePolicy__c
			) {
				toStamp.add(receipt);
			}
		}
		applyReceiptRates(toStamp);
	}

	/**
	 * @description: Pone a los cobros el tipo de su fecha de pago (o el último publicado antes), esa fecha y el
	 *               importe en pesos. En pesos el tipo es 1 aunque falte la fecha de pago. En UDI o dólares, sin
	 *               fecha de pago o sin tipo publicado, los deja vacíos. No guarda.
	 * @param receipts: Cobros con póliza, fecha de pago e importe.
	 */
	public static void applyReceiptRates(List<PolicyPaymentReceipt__c> receipts) {
		if (receipts.isEmpty()) {
			return;
		}
		Map<Id, String> currencyByPolicy = policyCurrencies(
			receipts,
			PolicyPaymentReceipt__c.insurancePolicy__c
		);
		Map<String, Set<Date>> daysByCurrency = new Map<String, Set<Date>>();
		for (PolicyPaymentReceipt__c receipt : receipts) {
			if (receipt.receiptDate__c == null) {
				continue;
			}
			String code = currencyOf(currencyByPolicy, receipt.insurancePolicy__c);
			if (!daysByCurrency.containsKey(code)) {
				daysByCurrency.put(code, new Set<Date>());
			}
			daysByCurrency.get(code).add(receipt.receiptDate__c);
		}
		Map<String, Map<Date, ExchangeRateService.Rate>> rates = ratesByCurrency(
			daysByCurrency
		);
		for (PolicyPaymentReceipt__c receipt : receipts) {
			String code = currencyOf(currencyByPolicy, receipt.insurancePolicy__c);
			ExchangeRateService.Rate rate = receipt.receiptDate__c == null
				? (code == ExchangeRateService.MXN
						? new ExchangeRateService.Rate(1, null)
						: null)
				: rates.get(code).get(receipt.receiptDate__c);
			receipt.exchangeRate__c = rate == null ? null : rate.value;
			receipt.exchangeRateDate__c = rate == null ? null : rate.rateDate;
			receipt.amountMxn__c = rate == null ||
				receipt.receiptAmount__c == null
				? null
				: (receipt.receiptAmount__c * rate.value)
						.setScale(2, RoundingMode.HALF_UP);
		}
	}

	/**
	 * @description: Antes de guardar cuotas: la que pasa a Cancelado o Condonado toma el tipo de hoy y queda fijo;
	 *               la que sale de esos estados lo pierde y vuelve al tipo de hoy.
	 * @param installments: Cuotas del trigger.
	 * @param oldMap: Valores anteriores; null al crear.
	 */
	public static void stampClosedInstallments(
		List<PaymentPlanInstallment__c> installments,
		Map<Id, PaymentPlanInstallment__c> oldMap
	) {
		List<PaymentPlanInstallment__c> toClose = new List<PaymentPlanInstallment__c>();
		List<Date> closeDays = new List<Date>();
		for (PaymentPlanInstallment__c installment : installments) {
			PaymentPlanInstallment__c old = oldMap == null
				? null
				: oldMap.get(installment.Id);
			Boolean isClosed = CLOSED_STATUSES.contains(
				installment.installmentStatus__c
			);
			Boolean wasClosed =
				old != null && CLOSED_STATUSES.contains(old.installmentStatus__c);
			if (isClosed && !wasClosed) {
				toClose.add(installment);
				closeDays.add(Date.today());
			} else if (!isClosed && wasClosed) {
				installment.closedExchangeRate__c = null;
				installment.closedExchangeRateDate__c = null;
			}
		}
		applyClosedRates(toClose, closeDays);
	}

	/**
	 * @description: Fija en cuotas cerradas el tipo del día indicado para cada una. No guarda.
	 * @param installments: Cuotas cerradas (con su plan).
	 * @param days: Día del cierre de cada cuota, en el mismo orden.
	 */
	public static void applyClosedRates(
		List<PaymentPlanInstallment__c> installments,
		List<Date> days
	) {
		if (installments.isEmpty()) {
			return;
		}
		Map<Id, String> currencyByPlan = planCurrencies(installments);
		Map<String, Set<Date>> daysByCurrency = new Map<String, Set<Date>>();
		for (Integer i = 0; i < installments.size(); i++) {
			String code = currencyOf(currencyByPlan, installments[i].paymentPlan__c);
			if (!daysByCurrency.containsKey(code)) {
				daysByCurrency.put(code, new Set<Date>());
			}
			daysByCurrency.get(code).add(days[i]);
		}
		Map<String, Map<Date, ExchangeRateService.Rate>> rates = ratesByCurrency(
			daysByCurrency
		);
		for (Integer i = 0; i < installments.size(); i++) {
			PaymentPlanInstallment__c installment = installments[i];
			Date day = days[i];
			ExchangeRateService.Rate rate = rates.get(
					currencyOf(currencyByPlan, installment.paymentPlan__c)
				)
				.get(day);
			installment.closedExchangeRate__c = rate == null ? null : rate.value;
			installment.closedExchangeRateDate__c = rate == null ? null : day;
		}
	}

	private static Map<String, Map<Date, ExchangeRateService.Rate>> ratesByCurrency(
		Map<String, Set<Date>> daysByCurrency
	) {
		Map<String, Map<Date, ExchangeRateService.Rate>> result = new Map<String, Map<Date, ExchangeRateService.Rate>>();
		for (String code : daysByCurrency.keySet()) {
			result.put(
				code,
				ExchangeRateService.ratesOn(code, daysByCurrency.get(code))
			);
		}
		for (
			String code : new List<String>{
				ExchangeRateService.MXN,
				ExchangeRateService.UDI,
				ExchangeRateService.USD
			}
		) {
			if (!result.containsKey(code)) {
				result.put(code, new Map<Date, ExchangeRateService.Rate>());
			}
		}
		return result;
	}

	private static Map<Id, String> policyCurrencies(
		List<SObject> records,
		Schema.SObjectField policyField
	) {
		Set<Id> policyIds = new Set<Id>();
		for (SObject record : records) {
			if (record.get(policyField) != null) {
				policyIds.add((Id) record.get(policyField));
			}
		}
		Map<Id, String> result = new Map<Id, String>();
		for (InsurancePolicy policy : [
			SELECT Id, Moneda__c
			FROM InsurancePolicy
			WHERE Id IN :policyIds
		]) {
			result.put(policy.Id, policy.Moneda__c);
		}
		return result;
	}

	private static Map<Id, String> planCurrencies(
		List<PaymentPlanInstallment__c> installments
	) {
		Set<Id> planIds = new Set<Id>();
		for (PaymentPlanInstallment__c installment : installments) {
			planIds.add(installment.paymentPlan__c);
		}
		Map<Id, String> result = new Map<Id, String>();
		for (PaymentPlan__c plan : [
			SELECT Id, insurancePolicy__r.Moneda__c
			FROM PaymentPlan__c
			WHERE Id IN :planIds
		]) {
			result.put(plan.Id, plan.insurancePolicy__r?.Moneda__c);
		}
		return result;
	}

	// Una póliza sin moneda reconocible se trata como en pesos, igual que en las fórmulas.
	private static String currencyOf(Map<Id, String> currencyById, Id recordId) {
		String code = CurrencyCodeService.normalize(currencyById.get(recordId));
		return code == null ? ExchangeRateService.MXN : code;
	}
}
