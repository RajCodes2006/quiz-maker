/** Keep aligned with private.normalize_question_prompt in SQL. */
export function normalizeQuestionPrompt(prompt:string):string{
 return prompt.normalize("NFKC").trim().toLocaleLowerCase("en").replace(/[\s\p{P}\p{S}]+/gu," ").trim();
}
