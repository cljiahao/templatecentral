import { cn } from '@/lib/utils';

interface BrandTextProps {
  className?: string;
}

export function BrandText({ className }: Readonly<BrandTextProps>) {
  return (
    <>
      <span className="text-brand-gradient">template</span>
      <span className={cn('text-foreground', className)}>Central</span>
    </>
  );
}
