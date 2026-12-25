import { assertEquals } from "jsr:@std/assert@1";
import { GENDER_COPY, pickGenderCopy } from "../_shared/reengagement-gender-copy.ts";

Deno.test("cowok mendapat varian cowok untuk template juara", () => {
  const copy = pickGenderCopy("cute_pleading_cat", "cowok", 101);
  assertEquals(GENDER_COPY.cute_pleading_cat.cowok.includes(copy!), true);
});
Deno.test("cewek mendapat varian cewek", () => {
  const copy = pickGenderCopy("social_match_hearts", "cewek", 7);
  assertEquals(GENDER_COPY.social_match_hearts.cewek.includes(copy!), true);
});
Deno.test("tanpa gender atau template lain memakai teks asli", () => {
  assertEquals(pickGenderCopy("cute_pleading_cat", null, 1), null);
  assertEquals(pickGenderCopy("ai_261207_1", "cowok", 1), null);
});
