import { buildRow, formatMoney } from "../policyRows";

// Intl separa el código del importe con un espacio duro.
const HARD_SPACE = new RegExp(String.fromCharCode(160), "g");
const label = (policy) =>
	buildRow(policy).premiumLabel.replace(HARD_SPACE, " ");

describe("policyRows", () => {
	it("la prima sale en la moneda de la póliza", () => {
		const base = { Id: "0YT000000000001", Name: "P-1", PremiumAmount: 3915.5 };
		expect(label({ ...base, Moneda__c: "MXN" })).toBe("$3,915.50");
		expect(label({ ...base, Moneda__c: "USD" })).toBe("USD 3,915.50");
		expect(label({ ...base, Moneda__c: "UDI" })).toBe("UDI 3,915.50");
	});

	it("sin moneda, en pesos; sin prima, vacío", () => {
		expect(formatMoney(1200)).toBe("$1,200.00");
		expect(formatMoney(null, "USD")).toBe("");
	});
});
