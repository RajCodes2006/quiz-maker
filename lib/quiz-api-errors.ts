export type DatabaseErrorLike = { code?: string; message?: string };
export type ApiErrorMapping = { status: number; message: string };

export function mapQuizStartError(error: DatabaseErrorLike): ApiErrorMapping {
  const message = error.message ?? "";
  if (error.code === "42501") return { status: 403, message: "You are not authorized to start this quiz." };
  if (error.code === "22023") return { status: 400, message: "Choose a valid subject and quiz length." };
  if (/limit reached|wait before starting/i.test(message)) return { status: 429, message: "Quiz start limit reached. Please wait before trying again." };
  if (/not enough published questions/i.test(message)) return { status: 409, message: "There are not enough eligible questions for this quiz length." };
  if (/subject is inactive or unavailable/i.test(message)) return { status: 404, message: "This subject is currently unavailable." };
  return { status: 500, message: "Could not create this quiz. Please retry." };
}

export function mapQuizSubmitError(error: DatabaseErrorLike): ApiErrorMapping {
  const message = error.message ?? "";
  if (error.code === "42501") return { status: 403, message: "You are not authorized to submit this quiz." };
  if (error.code === "22023") {
    return {
      status: 400,
      message: /answer every question|selected options are invalid/i.test(message)
        ? "Answer every question using one of its displayed options."
        : "Invalid quiz submission."
    };
  }
  if (/quiz session was not found/i.test(message)) return { status: 404, message: "Quiz session not found. Start a new quiz." };
  if (/expired/i.test(message)) return { status: 410, message: "This quiz session expired. Start a new quiz." };
  if (/already been submitted/i.test(message)) return { status: 409, message: "This quiz has already been submitted." };
  if (/answer every question|selected options are invalid/i.test(message)) return { status: 400, message: "Answer every question using one of its displayed options." };
  return { status: 500, message: "This quiz could not be submitted. Please retry." };
}
