import Foundation
import WhoopStore

// MARK: - Aura's own recipes
//
// Ordinary, quick meals written for Aura (24 Dec 2026). Amounts are grams as bought, for the whole recipe. The
// totals and the marks are worked out from the ingredients, never typed in.

/// The meals a day is planned in, in the order they are eaten.
public enum MealSlot: String, CaseIterable, Codable, Sendable {
    case breakfast, lunch, dinner, snack
}

public struct MealRecipe: Equatable, Sendable, Identifiable {
    public struct Part: Equatable, Sendable {
        public let food: MealFood
        public let grams: Double
    }

    public let id: String
    /// English; the app shows it in the wearer's language.
    public let name: String
    public let slots: [MealSlot]
    /// How many servings the amounts make.
    public let makes: Int
    public let minutes: Int
    public let parts: [Part]
    public let steps: String

    public var holds: Set<MealMark> { parts.reduce(into: []) { $0.formUnion($1.food.holds) } }
    /// Foods in it whose label can say more than their name does.
    public var readLabel: [MealFood] { parts.map(\.food).filter { !$0.mayHold.isEmpty } }
    /// For one serving.
    public var nutrients: Nutrients {
        Nutrients.total(parts.map { $0.food.per100g.scaled(by: $0.grams / 100) }).scaled(by: 1 / Double(makes))
    }
}

public enum MealRecipes {
    public static let byId: [String: MealRecipe] = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    private static func recipe(_ id: String, _ name: String, _ slots: [MealSlot], makes: Int = 1, minutes: Int,
                               _ amounts: String, _ steps: String) -> MealRecipe {
        MealRecipe(id: id, name: name, slots: slots, makes: makes, minutes: minutes, parts: parts(amounts), steps: steps)
    }

    /// "oats 60, milk 250": food ids and grams. An amount that does not read is left out, which the tests refuse.
    static func parts(_ amounts: String) -> [MealRecipe.Part] {
        amounts.components(separatedBy: ", ").compactMap { text in
            let words = text.split(separator: " ")
            guard words.count == 2, let food = MealFoods.byId[String(words[0])], let grams = Double(words[1]) else { return nil }
            return MealRecipe.Part(food: food, grams: grams)
        }
    }

    public static let all: [MealRecipe] = [
        recipe("oats-banana", "Porridge with banana and walnuts", [.breakfast], minutes: 10,
               "oats 60, milk 250, banana 118, walnuts 15, cinnamon 1",
               "Simmer the oats in the milk for five minutes, stirring. Top with sliced banana, walnuts and cinnamon."),
        recipe("yogurt-bowl", "Greek yogurt with berries and oats", [.breakfast], minutes: 5,
               "greekYogurt 250, blueberries 100, oats 40, honey 10",
               "Let the berries thaw a little. Stir the oats into the yogurt, then add the berries and honey."),
        recipe("eggs-toast", "Scrambled eggs on toast", [.breakfast], minutes: 10,
               "egg 150, wholeBread 70, butter 5, tomato 100, salt 0.5",
               "Whisk the eggs with the salt and set them slowly in the butter. Serve on the toast with sliced tomatoes."),
        recipe("spinach-omelette", "Spinach and feta omelette", [.breakfast, .lunch], minutes: 10,
               "egg 150, spinach 80, feta 40, oil 5",
               "Wilt the spinach in the oil. Pour in the beaten eggs, crumble the feta on top and fold when set."),
        recipe("tofu-scramble", "Tofu scramble with pepper", [.breakfast, .lunch], minutes: 15,
               "tofu 200, pepper 100, onion 40, spinach 50, oil 5, cumin 1, salt 0.5",
               "Fry the onion and pepper in the oil until soft. Crumble in the tofu with the cumin and salt, then stir in the spinach."),
        recipe("avocado-eggs", "Avocado and egg on toast", [.breakfast], minutes: 10,
               "wholeBread 70, avocado 60, egg 100, lemon 5, salt 0.5",
               "Boil the eggs for eight minutes. Mash the avocado with the lemon and salt, spread it on the toast and add the eggs."),
        recipe("cottage-apple", "Cottage cheese with apple and almonds", [.breakfast], minutes: 5,
               "cottage 250, apple 182, almonds 20, cinnamon 1",
               "Dice the apple. Serve it on the cottage cheese with the almonds and cinnamon."),
        recipe("overnight-oats", "Overnight oats with chia", [.breakfast], minutes: 5,
               "oats 60, soyMilk 300, chia 15, strawberries 120",
               "Stir everything together in a jar. Leave it in the fridge overnight, or for at least two hours."),
        recipe("cocoa-oats", "Cocoa protein porridge", [.breakfast], minutes: 10,
               "oats 50, soyMilk 300, soyProtein 20, cocoa 8, banana 118",
               "Simmer the oats in the soy milk for five minutes. Take it off the heat, stir in the cocoa and protein powder, and add the banana."),
        recipe("buckwheat-berries", "Buckwheat with berries and seeds", [.breakfast], minutes: 20,
               "buckwheat 60, soyMilk 250, blueberries 100, pumpkinSeeds 20",
               "Boil the buckwheat in water for 15 minutes and drain. Warm it with the soy milk, then add the berries and seeds."),
        recipe("sweet-potato-eggs", "Sweet potato hash with eggs", [.breakfast, .lunch], minutes: 25,
               "sweetPotato 200, egg 100, pepper 80, onion 40, oil 8, salt 0.5",
               "Dice the sweet potato small and fry it in the oil with the onion and pepper until tender. Salt it, make two gaps and cook the eggs in them."),
        recipe("bean-toast", "Tomato beans on toast", [.breakfast, .lunch], minutes: 15,
               "whiteBeans 200, cannedTomato 150, wholeBread 70, oil 5, garlic 3, paprika 1",
               "Warm the garlic and paprika in the oil. Add the tomatoes and beans, simmer for ten minutes and spoon over the toast."),
        recipe("chicken-rice", "Chicken, rice and broccoli", [.lunch, .dinner], minutes: 30,
               "chicken 170, brownRice 70, broccoli 200, oil 8, lemon 10, garlic 4, salt 1",
               "Boil the rice. Slice the chicken and fry it in the oil with the garlic until no pink is left. Steam the broccoli, then add the lemon and salt."),
        recipe("tuna-beans", "Tuna and white bean salad", [.lunch], minutes: 10,
               "tuna 120, whiteBeans 180, tomato 100, cucumber 100, onion 20, oil 10, lemon 10",
               "Slice the onion thinly and chop the vegetables. Mix with the beans and tuna, then add the oil and lemon."),
        recipe("lentil-soup", "Lentil soup with carrots", [.lunch, .dinner], makes: 4, minutes: 40,
               "lentils 360, carrot 250, onion 150, cannedTomato 400, oil 30, garlic 10, cumin 4, salt 4",
               "Soften the chopped onion, carrots and garlic in the oil with the cumin. Add the lentils, tomatoes, salt and plenty of water. Simmer for 30 minutes."),
        recipe("chickpea-quinoa", "Chickpea and quinoa salad", [.lunch], minutes: 20,
               "chickpeas 160, quinoa 60, cucumber 120, tomato 120, parsley 10, oil 8, lemon 15, salt 0.5",
               "Boil the quinoa for 15 minutes, drain and let it cool. Mix with the chickpeas, chopped vegetables and parsley, then add the oil, lemon and salt."),
        recipe("turkey-pita", "Turkey pita with yogurt", [.lunch], minutes: 20,
               "turkey 140, pita 64, greekYogurt 60, cucumber 80, lettuce 40, oil 3, paprika 1, salt 0.5",
               "Fry the turkey in the oil with the paprika and salt until no pink is left. Fill the warm pita with it, the salad and the yogurt."),
        recipe("chicken-avocado", "Chicken and avocado salad", [.lunch, .dinner], minutes: 20,
               "chicken 170, lettuce 120, avocado 80, tomato 100, cucumber 100, oil 8, lemon 10, salt 0.5",
               "Salt the chicken and fry it in half the oil until no pink is left. Slice it over the lettuce, vegetables and avocado, then add the lemon and the rest of the oil."),
        recipe("beef-chili", "Beef and bean chili", [.lunch, .dinner], makes: 4, minutes: 45,
               "beef 600, kidneyBeans 480, cannedTomato 800, onion 200, pepper 250, oil 20, garlic 10, cumin 4, paprika 4, salt 4",
               "Brown the beef in the oil with the onions, pepper and garlic. Add the spices, salt, tomatoes and beans. Simmer for 30 minutes."),
        recipe("salmon-potatoes", "Salmon with potatoes and green beans", [.dinner], minutes: 30,
               "salmon 150, potato 250, greenBeans 150, oil 4, lemon 10, salt 1",
               "Cut the potatoes small, coat them in the oil and salt, and roast at 200 °C for 15 minutes. Add the salmon and beans for 12 minutes more. Finish with the lemon."),
        recipe("beef-pasta", "Pasta with beef and tomato", [.lunch, .dinner], makes: 2, minutes: 30,
               "pasta 160, beef 300, cannedTomato 400, onion 100, carrot 100, oil 10, garlic 6, salt 2",
               "Fry the chopped onion, carrot and garlic in the oil, then brown the beef. Add the tomatoes and salt and simmer for 15 minutes. Mix with the boiled pasta."),
        recipe("tofu-stir-fry", "Tofu stir-fry with rice", [.lunch, .dinner], minutes: 30,
               "tofu 200, whiteRice 65, broccoli 120, pepper 80, carrot 50, soySauce 12, oil 6, ginger 5",
               "Boil the rice. Fry the diced tofu in the oil until golden. Add the ginger and chopped vegetables for five minutes, then the soy sauce."),
        recipe("cod-lentils", "Cod with lentils and spinach", [.dinner], minutes: 35,
               "cod 180, lentils 70, spinach 100, onion 60, oil 10, lemon 10, salt 1",
               "Boil the lentils for 25 minutes. Soften the onion in half the oil, then stir in the lentils, spinach and salt. Fry the cod in the rest of the oil until it flakes, and add the lemon."),
        recipe("shrimp-rice", "Fried rice with shrimp and peas", [.lunch, .dinner], minutes: 25,
               "shrimp 180, whiteRice 65, peas 100, egg 50, carrot 50, oil 8, ginger 5, salt 0.5",
               "Boil the rice and let it cool. Fry the ginger, carrot, peas and shrimp in the oil until the shrimp are pink. Stir in the egg, rice and salt."),
        recipe("pork-sweet-potato", "Pork with sweet potato and cabbage", [.dinner], minutes: 35,
               "pork 180, sweetPotato 250, cabbage 150, oil 8, paprika 1, salt 1",
               "Dice the sweet potato and roast it in half the oil at 200 °C for 25 minutes. Slice the pork, add the paprika and salt, and fry it in the rest of the oil until cooked through. Add the shredded cabbage for the last five minutes."),
        recipe("chickpea-curry", "Chickpea and spinach curry with rice", [.lunch, .dinner], makes: 4, minutes: 35,
               "chickpeas 800, cannedTomato 800, spinach 300, onion 200, whiteRice 200, oil 30, curry 12, ginger 20, garlic 10, salt 4",
               "Soften the onions, garlic and ginger in the oil, then add the curry powder. Add the tomatoes, chickpeas and salt and simmer for 20 minutes. Stir in the spinach and serve with the boiled rice."),
        recipe("red-lentil-dal", "Red lentil dal with rice", [.lunch, .dinner], makes: 4, minutes: 35,
               "redLentils 360, whiteRice 180, cannedTomato 400, onion 150, oil 30, curry 8, cumin 4, ginger 20, garlic 10, salt 5",
               "Soften the onion, garlic and ginger in the oil with the spices. Add the lentils, tomatoes, salt and three times as much water as lentils. Simmer for 20 minutes and serve with the boiled rice."),
        recipe("bean-tacos", "Black bean tacos", [.lunch, .dinner], minutes: 15,
               "cornTortilla 72, blackBeans 200, avocado 50, tomato 80, lettuce 40, corn 50, cumin 1, lemon 10, salt 0.5",
               "Warm the beans with the corn, cumin and salt until thick. Fill the warm tortillas with them, the avocado and the salad. Finish with the lemon."),
        recipe("tempeh-quinoa", "Tempeh with quinoa and cabbage", [.lunch, .dinner], minutes: 25,
               "tempeh 140, quinoa 50, cabbage 120, carrot 60, tahini 10, lemon 10, oil 4, salt 0.5",
               "Boil the quinoa for 15 minutes. Slice the tempeh and fry it in the oil until brown. Serve with the shredded cabbage and carrot, and the tahini mixed with the lemon, salt and a little water."),
        recipe("turkey-zucchini", "Turkey and zucchini pan", [.lunch, .dinner], minutes: 25,
               "turkey 180, zucchini 250, cannedTomato 150, mozzarella 30, oil 5, garlic 4, salt 1",
               "Brown the turkey in the oil with the garlic and salt. Add the diced zucchini and tomatoes for ten minutes, then melt the mozzarella on top."),
        recipe("salmon-broccoli", "Salmon with broccoli and avocado", [.lunch, .dinner], minutes: 25,
               "salmon 160, broccoli 250, avocado 50, lemon 10, oil 4, salt 1",
               "Salt the salmon and fry it in the oil for four minutes on each side. Steam the broccoli. Serve with the avocado and lemon."),
        recipe("lentil-pasta", "Pasta with lentils and tomato", [.lunch, .dinner], makes: 2, minutes: 35,
               "pasta 150, lentils 120, cannedTomato 400, carrot 100, onion 100, oil 14, garlic 6, salt 2",
               "Soften the chopped onion, carrot and garlic in the oil. Add the lentils, tomatoes, salt and enough water to cover, and simmer for 25 minutes. Mix with the boiled pasta."),
        recipe("potato-cottage", "Baked potato with cottage cheese", [.lunch], minutes: 50,
               "potato 350, cottage 250, cucumber 100, parsley 10, oil 5, salt 0.5",
               "Prick the potatoes and bake them at 200 °C for 45 minutes, until soft. Open them and add the oil, salt, cottage cheese, cucumber and parsley."),
        recipe("tofu-greens", "Crispy tofu with greens and tahini", [.lunch, .dinner], minutes: 25,
               "tofu 220, broccoli 200, spinach 100, tahini 15, lemon 10, oil 5, garlic 4, salt 1",
               "Dice the tofu and fry it in the oil until crisp. Add the garlic, broccoli and a splash of water, cover for four minutes, then add the spinach and salt. Mix the tahini and lemon and pour it over."),
        recipe("feta-chickpeas", "Baked chickpeas with feta", [.lunch, .dinner], minutes: 35,
               "chickpeas 180, feta 60, pepper 120, zucchini 150, onion 60, oil 6",
               "Mix the chickpeas and chopped vegetables with the oil on a tray. Bake at 200 °C for 25 minutes, with the feta on top for the last ten."),
        recipe("eggs-tomato", "Eggs baked in tomato and pepper", [.lunch, .dinner], minutes: 25,
               "egg 150, cannedTomato 300, pepper 120, onion 60, feta 30, oil 6, cumin 1, paprika 1",
               "Soften the onion and pepper in the oil with the spices. Add the tomatoes and simmer for ten minutes. Break in the eggs, cover until they set and add the feta."),
        recipe("apple-peanut", "Apple with peanut butter", [.snack], minutes: 2,
               "apple 182, peanutButter 20",
               "Slice the apple and dip it in the peanut butter."),
        recipe("yogurt-strawberry", "Greek yogurt with strawberries", [.snack], minutes: 2,
               "greekYogurt 200, strawberries 100",
               "Let the strawberries thaw a little and stir them into the yogurt."),
        recipe("soy-shake", "Soy and banana shake", [.snack], minutes: 5,
               "soyMilk 300, soyProtein 25, banana 118",
               "Blend the soy milk, protein powder and banana until smooth."),
        recipe("edamame", "Edamame with salt", [.snack], minutes: 8,
               "edamame 150, salt 0.5",
               "Boil the edamame for five minutes, drain and salt."),
        recipe("hummus-carrots", "Carrots with chickpea dip", [.snack], minutes: 10,
               "chickpeas 100, tahini 10, lemon 10, carrot 120, garlic 1, salt 0.5",
               "Mash or blend the chickpeas with the tahini, lemon, garlic, salt and a little water. Dip the carrots in it."),
        recipe("almonds-orange", "Orange and almonds", [.snack], minutes: 1,
               "orange 131, almonds 25",
               "Peel the orange and eat it with the almonds."),
        recipe("cottage-cucumber", "Cottage cheese with cucumber", [.snack], minutes: 3,
               "cottage 200, cucumber 150, oil 3",
               "Slice the cucumber, add the cottage cheese and pour the oil over."),
        recipe("eggs-tomatoes", "Boiled eggs with tomatoes", [.snack], minutes: 10,
               "egg 100, tomato 150, salt 0.5",
               "Boil the eggs for nine minutes. Serve with the tomatoes and salt."),
        recipe("pear-seeds", "Pear with pumpkin seeds", [.snack], minutes: 1,
               "pear 178, pumpkinSeeds 20",
               "Slice the pear and scatter the seeds over it."),
        recipe("rice-cakes", "Rice cakes with peanut butter and banana", [.snack], minutes: 3,
               "riceCakes 18, peanutButter 16, banana 59",
               "Spread the peanut butter on the rice cakes and add the sliced banana."),
    ]
}
