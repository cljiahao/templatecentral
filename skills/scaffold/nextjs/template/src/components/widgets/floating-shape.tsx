import { cn } from '@/lib/utils';
import Image from 'next/image';

interface FloatingShapeProps {
  src?: string;
  alt?: string;
  imageClassName?: string;
  className?: string;
}

export function FloatingShape({
  src = '/image_assets/default-square.svg',
  alt = '',
  imageClassName,
  className,
}: Readonly<FloatingShapeProps>) {
  return (
    <div
      aria-hidden="true"
      className={cn(
        className,
        'animate-float pointer-events-none absolute hidden opacity-80 xl:block'
      )}
    >
      <Image src={src} alt={alt} fill className={cn(imageClassName, 'object-contain')} />
    </div>
  );
}
