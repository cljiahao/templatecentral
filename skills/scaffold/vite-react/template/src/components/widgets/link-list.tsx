import { cn } from '@/lib/utils';

export interface LinkItem {
  label: string;
  href: string;
  target?: string;
}

interface LinkListProps {
  links: LinkItem[];
  className?: string;
}

export function LinkList({ links, className }: Readonly<LinkListProps>) {
  return (
    <div className="flex items-center gap-6">
      {links.map((link) => (
        <a
          key={link.label}
          href={link.href}
          target={link.target}
          rel={link.target === '_blank' ? 'noopener noreferrer' : undefined}
          className={cn('hover:text-primary font-semibold transition-colors', className)}
        >
          {link.label}
        </a>
      ))}
    </div>
  );
}
