// Short words for the JSON schemas Claude answers in.

export const str = { type: 'string' };
export const num = { type: 'number' };
export const bool = { type: 'boolean' };
export const obj = (properties: Record<string, unknown>, required = Object.keys(properties)) => ({ type: 'object', properties, required, additionalProperties: false });
export const list = (items: unknown) => ({ type: 'array', items });
export const maybe = (s: { type: string }) => ({ ...s, type: [s.type, 'null'] });
export const pick = (...values: string[]) => ({ type: 'string', enum: values });

export const MACROS = obj({ kcal: num, protein: num, carbs: num, fat: num });

/** Where food is kept. */
export const PLACE = pick('fridge', 'freezer', 'pantry', 'counter');

export const FOOD = obj({
  key: { ...str, description: 'Short kebab-case id. Reuse the key of a food already in the kitchen.' },
  name: { ...str, description: 'What a cook calls it: "Greek yogurt".' },
  product: { ...str, description: 'The exact product on the shelf, with its brand: "Fage Total 2% Greek Yogurt".' },
  packGrams: { ...num, description: 'Edible grams in one pack.' },
  packLabel: { ...str, description: 'The size on the pack: "32 oz", "12 ct".' },
  price: maybe(num),
  section: { ...str, description: 'Where in the store: Produce, Meat, Dairy, Frozen, Bakery, Pantry, Spices.' },
  location: PLACE,
  shelfLifeDays: num,
  per100: MACROS,
});

export const INGREDIENT = obj({
  food: { ...str, description: 'The key of a food.' },
  grams: { ...num, description: 'Grams for ONE serving, weighed as the per100 values are (raw unless the product is sold cooked).' },
  qty: { ...num, description: 'The same amount in kitchen measures: 0.5' },
  unit: { ...str, description: '"cup", "tbsp", "fillet"; "whole" for eggs and fruit.' },
});
