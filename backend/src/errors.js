/** Ошибка приложения с HTTP-статусом и машинно-читаемым кодом для клиента. */
export class AppError extends Error {
  constructor(status, code, message, details) {
    super(message);
    this.status = status;
    this.code = code;
    this.details = details;
  }
}

export const notFound = (what = 'Ресурс') => new AppError(404, 'NOT_FOUND', `${what} не найден`);
