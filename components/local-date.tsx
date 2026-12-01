"use client";
import { useEffect, useState } from "react";
type Props = { value: string | Date; className?: string };
export default function LocalDate({ value, className }: Props) {
  const isoValue = value instanceof Date ? value.toISOString() : value;
  const [formatted, setFormatted] = useState("");
  useEffect(() => {
    const date = new Date(isoValue);
    setFormatted(Number.isNaN(date.getTime()) ? "Invalid date" : date.toLocaleString());
  }, [isoValue]);
  return <time className={className} dateTime={isoValue}>{formatted || "—"}</time>;
}
