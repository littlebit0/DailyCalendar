/** 앱에 돌려줄 오류. 앱은 code로 문구를 고르며, 여기에 개인정보를 넣지 않는다. */
export class ApiError extends Error {
  constructor(
    readonly status: number,
    readonly code: string,
  ) {
    super(code);
  }
}
